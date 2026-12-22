"""Stash /v1 tools — which tools a coding save names, and where each one really lives.

  POST /v1/tools        {items: [ToolsItem]}  -> {tools: [[{name, what, said, job}]]}, by position
  POST /v1/tools/repos  {tools: [{name, what, link?}]} -> {repos: [Repo | null]}, by position

Its own module and its own router, mounted in app.py, like about_api before it.

The Code screen lists tools, not videos, so the same tool named by four creators has to come out
as one thing with one name. The first route reads a save's words once and names the tools in it;
the second turns a name into a GitHub repository. They are two routes because they age
differently: what a video says never changes, a repository's stars and upkeep do.

An install line is code somebody will paste into a shell, so it is held to more than a link is:
it comes only from the repository's own README, only from a repository with INSTALL_MIN_STARS,
only when it starts with a known installer, names the tool, and carries no shell operator. The
answer is cached for every account, so nothing a request sends can choose the repository: a link
from the video is part of the cache key, and the search result is picked among GitHub's own
most-starred matches.

Money: no quota moves. Each item spends one unit of a daily counter of its own (TOOLCAP, REPOCAP),
charged before anything is called. GitHub's search needs no key and costs nothing.

shortcut: without a token GitHub allows ten searches a minute from this box, for everyone. The
gap below spaces them; a token in Secrets Manager triples it when first syncs start to queue.
"""
import hashlib
import json
import logging
import re
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from urllib.parse import urlparse

import requests
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, field_validator

import api_v1
from about_api import UPSTREAM_RETRY_AFTER, _chat, charge_daily, is_upstream_trouble, strip_tags
from cloud_import_store import DynamoImportStore, _dynamo_value
from haul_offers_api import _fresh, _words
from stash_auth import entitled_store

log = logging.getLogger("stash-webhook")

router = APIRouter(prefix="/v1")

MAX_ITEMS = 8
MAX_REPOS = 3  # each can wait for two search slots
MAX_TEXT_BYTES = 24 * 1024  # what ToolsItem in the Kit clamps to, all of it Cyrillic
TOOL_DAILY_CAP = 1000
REPO_DAILY_CAP = 500
MAX_TOOLS = 25  # CodeData.maxItems
TOOLS_MAX_TOKENS = 1600

JOBS = ("design", "coding", "agents", "memory", "data", "local", "automation", "system", "other")

TOOLS_SYSTEM_PROMPT = """You read what a saved tech video says and name the software tools it is telling the viewer about.
Answer with ONLY a JSON array, no prose and no Markdown fences. Each entry:
{"name": string, "what": string, "said": string, "job": string}

List a tool when the video recommends it, shows it, explains it or reviews it: an app, a
website people use, a library, a repository, a plugin, a skill, an MCP server, a model. Do not
list:
- the program the tool is for or runs in, when the video takes it for granted. A video about
  three skills for Claude Code lists the three skills, not Claude Code; a video about Claude
  Code itself lists Claude Code;
- companies, people, programming languages, file formats, social networks, books, courses;
- hardware of any kind: monitors, docks, drives, chargers, chips, boards, smart home devices;
- a command, mode or feature inside a program ("/polish", "planning mode", "the clear command");
- ideas and techniques ("RAG", "vibe coding", "prompt engineering");
- anything mentioned only as a comparison.
No tool is a common, correct answer: [].

"name" is the tool's own name, as its makers write it, one to four words. Transcripts are typed
by a machine that mishears names: "Cloud Code" is Claude Code, "taste kill" is Taste Skill. Use
the caption and the on-screen text to get the spelling right, and never invent a name. Several
videos name the same tool, so write it the plain way every time: "Impeccable", not "Impeccable
design skill"; "n8n", not "n8n.io". One person's own skill, kit or system is "<Person>'s skills",
as in "Emil Kowalski's skills".
"what" says what the tool is, in plain words, at most 8 words, no full stop.
"said" is what this video says about it, in your own words, one sentence of at most 14 words. Do
not mention the video or its creator.
"job" is the one of these it helps with: "design" (how an interface looks or moves), "coding"
(writing, reviewing or testing code), "agents" (extending or running AI agents), "memory"
(notes, context or knowledge for AI), "data" (scraping, research, documents), "local" (running
AI models yourself), "automation" (workflows between apps), "system" (setting up or tuning a
computer or a network), "other"."""


class Point(BaseModel):
    text: str = ""
    detail: str = ""


class ToolsItem(BaseModel):
    videoID: str
    title: str = ""
    transcript: str = ""
    ocrText: str = ""
    caption: str = ""
    summary: str = ""
    points: list[Point] = []


class ToolsRequest(BaseModel):
    items: list[ToolsItem]


# What the other tools are used in. Nineteen of one library's 168 saves named Claude Code, nearly
# all of them on the way to naming something else, so these count only when they stand alone.
PLATFORMS = {"claude", "claudecode", "chatgpt", "gemini", "codex", "github", "linux", "windows", "macos"}


def build_tools_prompt(item: ToolsItem) -> str:
    points = "\n".join(f"- {p.text}: {p.detail}" if p.detail else f"- {p.text}" for p in item.points)
    material = [("Title", item.title), ("Caption", strip_tags(item.caption)),
                ("Points", points), ("Summary", item.summary),
                ("On-screen text", item.ocrText), ("Transcript", item.transcript)]
    return "\n\n".join(f"{label}: {text.strip()}" for label, text in material if text.strip())


def parse_tools(answer: str) -> list[dict]:
    """The model's array, cleaned: named entries only, one per name, jobs on the list."""
    start, end = answer.find("["), answer.rfind("]")
    if start < 0 or end < start:
        raise ValueError("no JSON array in the tools answer")
    tools, seen = [], set()
    for raw in json.loads(answer[start:end + 1]):
        if not isinstance(raw, dict):
            continue
        field = lambda key, size: " ".join(str(raw.get(key) or "").split())[:size]  # noqa: E731
        name = field("name", 60)
        key = "".join(_words(name))
        if not key or key in seen:
            continue
        seen.add(key)
        job = field("job", 20).lower()
        tools.append({"name": name, "what": field("what", 90).rstrip("."),
                      "said": field("said", 160), "job": job if job in JOBS else "other"})
    others = [tool for tool in tools if "".join(_words(tool["name"])) not in PLATFORMS]
    return (others or tools)[:MAX_TOOLS]


def _ask(system: str, prompt: str, max_tokens: int) -> str:
    return _chat(api_v1.BEDROCK_URL, api_v1.BEDROCK_MODEL, api_v1._bedrock_token(),
                 system, prompt, max_tokens)


def name_tools(item: ToolsItem) -> list[dict]:
    prompt = build_tools_prompt(item)
    return parse_tools(_ask(TOOLS_SYSTEM_PROMPT, prompt, TOOLS_MAX_TOKENS)) if prompt else []


@router.post("/tools")
def tools(body: ToolsRequest, store: DynamoImportStore = Depends(entitled_store)):
    """The tools each save names, in the order the saves were sent. Failures follow /about: a 502
    is about the saves sent, a 503 is the model's provider and the same for every save."""
    items = body.items
    if not 1 <= len(items) <= MAX_ITEMS:
        raise HTTPException(status_code=422, detail=f"1..{MAX_ITEMS} items per request")
    if any(len(build_tools_prompt(item).encode()) > MAX_TEXT_BYTES for item in items):
        raise HTTPException(status_code=422, detail=f"an item's text is over {MAX_TEXT_BYTES} bytes")
    for _ in items:
        charge_daily(store, "TOOLCAP", TOOL_DAILY_CAP, "tools")
    try:
        with ThreadPoolExecutor(max_workers=MAX_ITEMS) as pool:
            return {"tools": list(pool.map(name_tools, items))}
    except Exception as error:
        raise _failure("tools", error)


def _failure(what: str, error: Exception) -> HTTPException:
    log.warning("%s failed: %s", what, error, exc_info=True)
    if is_upstream_trouble(error):
        return HTTPException(status_code=503, detail=f"{what} unavailable",
                             headers={"Retry-After": str(UPSTREAM_RETRY_AFTER)})
    return HTTPException(status_code=502, detail=f"{what} unavailable")


# ---------------------------------------------------------------- GitHub

SEARCH_GAP = 6.5
SEARCH_COOLDOWN = 60.0
SEARCH_URL = "https://api.github.com/search/repositories"
GITHUB_HEADERS = {"Accept": "application/vnd.github+json", "User-Agent": "stash-webhook"}
_search_lock = threading.Lock()
_search_clock = {"next": 0.0, "refused_until": 0.0}

REPO_CACHE_HOURS = 24 * 7
CANDIDATES = 6
# Under this a same-named repository is as likely somebody's homework as the tool in the video.
MIN_STARS = 100
INSTALL_MIN_STARS = 1000

PICK_SYSTEM_PROMPT = """A video recommended a software tool. Below are the tool and numbered GitHub repositories. Answer
with one line of JSON: {"why": string, "number": integer}. "why" is at most 12 words. "number" is
the repository that IS that tool, or 0 when none is.
- The name must match and the description must be about the same thing. A description in other
  words is fine. Of several, the one with far more stars is the original.
- Many of these tools are themselves plugins, skills or servers for Claude or another agent; then
  the plugin's own repository is the answer.
- A wrapper, port, theme, tutorial, list or clone of the tool is not the tool.
- A closed product (Perplexity, Framer) usually has no repository of its own: 0."""


def _github_search(query: str) -> list[dict]:
    """GitHub's most-starred matches. Raises requests.HTTPError when it refuses."""
    with _search_lock:
        now = time.monotonic()
        if now < _search_clock["refused_until"]:
            raise requests.ConnectionError("GitHub search cooling down")
        if (wait := _search_clock["next"] - now) > 0:
            time.sleep(wait)
        _search_clock["next"] = time.monotonic() + SEARCH_GAP
        response = requests.get(SEARCH_URL, headers=GITHUB_HEADERS, timeout=15, params={
            "q": query, "sort": "stars", "per_page": CANDIDATES})
        if response.status_code in (403, 429):
            _search_clock["refused_until"] = time.monotonic() + SEARCH_COOLDOWN
            raise requests.ConnectionError(f"GitHub search {response.status_code}")
    if response.status_code == 422:
        return []  # a query it cannot read, or a repository that is not there
    if response.status_code != 200:
        raise requests.HTTPError(f"GitHub search {response.status_code}", response=response)
    return response.json().get("items") or []


def _readme(full_name: str) -> str:
    """The README from GitHub's raw host, which the API's hourly limit does not cover."""
    for file in ("README.md", "readme.md", "Readme.md"):
        try:
            response = requests.get(f"https://raw.githubusercontent.com/{full_name}/HEAD/{file}",
                                    headers=GITHUB_HEADERS, timeout=10)
        except requests.RequestException:
            return ""
        if response.status_code == 200:
            return response.text[:200_000]
    return ""


_INSTALL = re.compile(
    r"^(?:\$\s+|>\s+)?((?:npx|npm i|npm install|pnpm add|bun add|pip install|pip3 install|pipx install|"
    r"uv tool install|uvx|brew install|cargo install|winget install|claude mcp add|"
    r"/plugin install)\s\S.*)$")
# Any other marketplace has to be added first, so the line alone would fail.
_FOREIGN_PLUGIN = re.compile(r"^/plugin install (?!\S+@claude-plugins-official$)")
# Nothing that chains, pipes, substitutes or redirects: one program, plain arguments.
_PLAIN_ARGUMENTS = re.compile(r"[\w@./:=+\[\]\"' -]+")
_PIPED_INSTALLER = re.compile(r"\b(?:curl|wget|irm|iwr)\b.*\|\s*(?:sudo\s+)?(?:ba|z)?(?:sh|iex)\b", re.I)
_NOT_INSTALLING = re.compile(r"\b(uninstall|remove|detect|--help|--version)\b")


def install_line(readme: str, full_name: str) -> str:
    """The first line of the README that installs this very tool, or "".

    A tool that also ships an agent skill for itself lists `npx skills add` too, often first, and
    that installs instructions rather than the tool: it is the answer only when nothing else is.
    A README that opens with a script piped into a shell gets no line at all: we do not offer that
    script, and what follows it is some other part ("pip install ollama" is Ollama's Python client).
    """
    owner, repo = full_name.lower().split("/")
    names = {"".join(_words(part)) for part in (owner, repo)}
    skill = ""
    for line in readme.splitlines():
        if _PIPED_INSTALLER.search(line):
            break
        match = _INSTALL.match(line.strip().strip("`").strip())
        if not match:
            continue
        command = re.split(r"\s+#", match.group(1))[0].strip()
        if (len(command) <= 120 and _PLAIN_ARGUMENTS.fullmatch(command)
                and not _NOT_INSTALLING.search(command) and not _FOREIGN_PLUGIN.match(command)
                and any(name in "".join(_words(command)) for name in names)):
            if not command.startswith("npx skills"):
                return command
            skill = skill or command
    return skill


def _repo_out(item: dict) -> dict:
    full_name, stars = item["full_name"], int(item.get("stargazers_count") or 0)
    license_id = (item.get("license") or {}).get("spdx_id") or ""
    return {
        "fullName": full_name,
        "url": f"https://github.com/{full_name}",
        "about": " ".join((item.get("description") or "").split())[:200],
        "stars": stars,
        "license": "" if license_id == "NOASSERTION" else license_id,
        "pushedAt": item.get("pushed_at") or "",
        "archived": bool(item.get("archived")),
        "install": install_line(_readme(full_name), full_name) if stars >= INSTALL_MIN_STARS else "",
    }


def linked_repo(link: str | None) -> str | None:
    """owner/name when the link is a GitHub repository, else None."""
    parsed = urlparse(link or "")
    parts = [part for part in parsed.path.split("/") if part]
    if (parsed.hostname or "").removeprefix("www.") != "github.com" or len(parts) < 2:
        return None
    full_name = f"{parts[0]}/{parts[1].removesuffix('.git')}"
    return full_name if re.fullmatch(r"[\w.-]+/[\w.-]+", full_name) else None


# Words that say what sort of thing a tool is rather than which one.
_GENERIC = {"skill", "skills", "plugin", "plugins", "mcp", "server", "cli", "app", "ai", "tool", "the", "s"}


def find_repo(name: str, what: str) -> dict | None:
    words = _words(name)
    core = [word for word in words if word not in _GENERIC] or words
    # "Taste Skill" lives at taste-skill, "Context 7" at context7, and a person's collection
    # ("Emil Kowalski's skills") under their account rather than in any repository's name.
    queries = [f"{' '.join(core)} in:name"]
    if len(core) > 1:
        queries.append(f"user:{''.join(core)}" if len(core) < len(words) else f"{''.join(core)} in:name")
    for query in queries:
        found = [item for item in _github_search(query)
                 if int(item.get("stargazers_count") or 0) >= MIN_STARS and not item.get("fork")]
        if not found:
            continue
        listing = "\n".join(
            f"{number}. {item['full_name']} ({item['stargazers_count']} stars): "
            f"{(item.get('description') or '')[:160]}" for number, item in enumerate(found, 1))
        answer = _ask(PICK_SYSTEM_PROMPT, f"Tool: {name}\nWhat it is: {what}\n\n{listing}", 80)
        number = re.search(r'"number"\s*:\s*(\d+)', answer)
        if number and 1 <= int(number.group(1)) <= len(found):
            return _repo_out(found[int(number.group(1)) - 1])
    return None


class ToolQuery(BaseModel):
    name: str
    what: str = ""
    link: str | None = None

    @field_validator("name")
    @classmethod
    def name_must_say_something(cls, value: str) -> str:
        # Letters and digits only: a name must not smuggle in a search qualifier ("user:").
        value = " ".join(value.split())
        if not _words(value) or len(value) > 60:
            raise ValueError("name must be 1..60 characters with a letter or digit")
        return value

    @field_validator("what")
    @classmethod
    def what_is_short(cls, value: str) -> str:
        return " ".join(value.split())[:120]


class ReposRequest(BaseModel):
    tools: list[ToolQuery]


def _repo_key(query: ToolQuery) -> dict[str, str]:
    """Shared by every account. A linked repository is part of the key, so one account's link
    never becomes another's answer."""
    slug = "".join(_words(query.name)) + "|" + (linked_repo(query.link) or "").lower()
    return {"PK": f"REPO#{hashlib.sha256(slug.encode()).hexdigest()[:24]}", "SK": "REPO"}


@router.post("/tools/repos")
def repos(body: ReposRequest, store: DynamoImportStore = Depends(entitled_store)):
    """Where each tool lives on GitHub, or null for one with no repository of its own.

    A miss is cached like a hit. What was found before a failure is cached too, so the app's next
    try picks up where this one stopped.
    """
    if not 1 <= len(body.tools) <= MAX_REPOS:
        raise HTTPException(status_code=422, detail=f"1..{MAX_REPOS} tools per request")
    out = []
    for query in body.tools:
        key = _repo_key(query)
        cached = store.table.get_item(Key=key).get("Item")
        if cached and _fresh(cached, hours=REPO_CACHE_HOURS):
            repo = cached.get("repo")
            out.append({**repo, "stars": int(repo["stars"])} if repo else None)
            continue
        charge_daily(store, "REPOCAP", REPO_DAILY_CAP, "tool lookup")
        try:
            linked = linked_repo(query.link)
            hits = _github_search(f"repo:{linked}") if linked else []
            repo = _repo_out(hits[0]) if hits else find_repo(query.name, query.what)
        except Exception as error:
            raise _failure("tool lookup", error)
        store.table.put_item(Item={**key, "repo": _dynamo_value(repo),
                                   "checkedAt": datetime.now(timezone.utc).isoformat()})
        out.append(repo)
    return {"repos": out}
