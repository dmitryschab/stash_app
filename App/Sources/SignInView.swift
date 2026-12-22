// SignInView.swift
//
// The gate. Nothing else in the app renders until StashSession holds a server-verified
// session, so this is also the only screen that ever talks to Apple.
//
// Sign in with Apple, plus "Continue with TikTok" in EEA/UK storefronts once TikTok approves
// Login Kit (`TikTokLogin.signInEnabled`) — no email/password, no anonymous mode. Under both
// sits "Look around a sample library first" (`StashSession.startSamplePreview`): the shell over
// seeded saves with no account and nothing sent to the box, so the app can be seen before it asks for
// anything. It is not an account; importing anything still starts here. TikTok sits
// under Apple's button and is drawn quieter: guideline 4.8 wants Apple offered as an equal
// option next to any third-party login. The Apple request asks for NO scopes: the contract only needs the identity token's `sub`, and asking
// for .email/.fullName would add data types to PrivacyInfo.xcprivacy and to the App Store
// privacy answers for nothing. The button is Apple's own `SignInWithAppleButton`; custom-drawn
// lookalikes get rejected.
//
// Sign-up is open — the App Store price is the gate, not an invite code. The code field is
// therefore hidden behind a "Have a code?" button rather than shown to every buyer: its only
// remaining job is letting App Review redeem a `--demo` code, which seeds them a populated
// library. The App Review notes have to name that button, or a reviewer signs in successfully
// and lands in an empty app.
//
// This is also where the two disclosures live, because it is the last screen before any data
// moves: who sees the saves (Apple's anonymous ID, then Groq and AWS Bedrock — guideline
// 5.1.2(i)) and what pressing the button agrees to (guideline 5.1.1(i)). Consent is by
// continuation, not a checkbox, so the "By continuing…" line sits directly above the Apple
// button with both documents linked — the code field, on the rare run where it is open, is
// the only thing that ever comes between them, and it is there because that button submits it.

import AuthenticationServices
import SwiftUI
import TikTokBrainKit

struct SignInView: View {
    @Environment(\.colorScheme) private var colorScheme
    private var session = StashSession.shared

    @State private var inviteCode = ""
    @State private var showsCodeField = false
    @State private var isWorking = false
    @State private var error: String?
    /// The storefront a TikTok sign-in sends; nil hides the button (off, or outside the region).
    @State private var tiktokStorefront: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            appTile
            Text("Your saves, sorted")
                .font(.archivo(27, .heavy))
                .foregroundStyle(Color.stashInk)
                .multilineTextAlignment(.leading)
                .padding(.top, 20)
            Text("Stash turns the videos you bookmark on TikTok into a searchable library. Sign in to keep it yours.")
                .font(.archivo(14))
                .foregroundStyle(Color.stashMuted)
                .multilineTextAlignment(.leading)
                .lineSpacing(4)
                .frame(maxWidth: 300, alignment: .leading)
                .padding(.top, 10)

            if !showsCodeField { codeToggle.padding(.top, 20) }
            if let error { errorLine(error).padding(.top, 18) }

            Spacer()

            cloudNote.frame(maxWidth: .infinity)
            consentLine.frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 16)

            // Opened, the field sits on the button it submits through, not a screenful above it.
            if showsCodeField { inviteField.padding(.bottom, 16) }

            SignInWithAppleButton(.signIn, onRequest: { request in
                request.requestedScopes = [.email]
            }, onCompletion: handle)
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 52)
            .clipShape(Capsule())
            .disabled(isWorking)
            .opacity(isWorking ? 0.5 : 1)
            .overlay {
                if isWorking { ProgressView().tint(.stashOnInk) }
            }

            if let tiktokStorefront {
                Button { signInWithTikTok(storefront: tiktokStorefront) } label: {
                    Text("Continue with TikTok")
                        .font(.archivo(17, .semibold))
                        .foregroundStyle(Color.stashInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .overlay(Capsule().strokeBorder(Color.stashInk.opacity(0.3), lineWidth: 1.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(.stashPress)
                .disabled(isWorking)
                .opacity(isWorking ? 0.5 : 1)
                .padding(.top, 12)
            }

            if StashSession.offersSamplePreview {
                Button { session.startSamplePreview() } label: {
                    Text("Look around a sample library first")
                        .font(.archivo(15, .semibold))
                        .foregroundStyle(Color.stashInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.stashPress)
                .disabled(isWorking)
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, StashSession.offersSamplePreview ? 8 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.stashBackground.ignoresSafeArea())
        .animation(.stash(.easeInOut(duration: 0.2)), value: showsCodeField)
        .task {
            if TikTokLogin.signInEnabled {
                tiktokStorefront = await TikTokConnectSection.regionStorefront()
            }
        }
    }

    /// Guideline 5.1.2(i): the two third parties that see the user's saves, named before the
    /// account exists rather than in a policy page nobody opens. Deliberately the same two names
    /// the privacy policy lists as sub-processors — Groq gets the audio, Bedrock gets the text.
    ///
    /// What Apple hands over leads, because it is the first thing that moves. It used to be its
    /// own `InfoChip` above this paragraph, which made three stacked grey blocks out of one
    /// subject: who sees your data.
    private var cloudNote: some View {
        Text("\(tiktokStorefront == nil ? "Apple shares only an anonymous ID." : "Apple shares only an anonymous ID, TikTok your display name.") To sort your saves, Stash sends their audio to Groq for speech-to-text and their text to AWS Bedrock for analysis.")
            .font(.archivo(12))
            .foregroundStyle(Color.stashMuted)
            .multilineTextAlignment(.center)
            .lineSpacing(3)
            .frame(maxWidth: 320)
    }

    /// Consent is by continuation — there is no checkbox anywhere — so the agreement has to be
    /// stated on the button the user is about to press, with both documents one tap away.
    private var consentLine: some View {
        Text("By continuing you agree to the [Terms](https://stash.dmitrijs.dev/terms) and [Privacy Policy](https://stash.dmitrijs.dev/privacy).")
            .font(.archivo(12, .semibold))
            .foregroundStyle(Color.stashMuted)
            .tint(Color.stashInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
    }

    /// The ink app tile with the cream bookmark mark (same mark as the connect flow).
    private var appTile: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color.stashInk)
            .frame(width: 88, height: 88)
            .overlay(
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(Color.stashOnInk)
            )
            .shadow(color: Color.stashDeepInk.opacity(0.22), radius: 15, y: 8)
    }

    /// Deliberately quiet: a buyer never needs this, and a prominent code box on a paid app's
    /// first screen reads as "you also need permission to be here".
    private var codeToggle: some View {
        Button { showsCodeField = true } label: {
            Micro(text: "Have a code?", size: 12,
                  color: .stashMuted, weight: .semibold)
                .minTapTarget()
        }
        .buttonStyle(.stashPress)
    }

    private var inviteField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Micro(text: "Code", size: 12)
            TextField("", text: $inviteCode)
                .font(.archivo(17, .semibold))
                .foregroundStyle(Color.stashInk)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .padding(.horizontal, 16)
                .frame(height: 52)
                .background(Color.stashSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.stashInk.opacity(0.3), lineWidth: 1.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorLine(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .bold))
            Text(message)
                .font(.archivo(13, .semibold))
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(Color.categoryRecipe)
    }

    // MARK: - TikTok

    private func signInWithTikTok(storefront: String) {
        isWorking = true
        error = nil
        Task {
            defer { isWorking = false }
            do {
                guard let grant = try await TikTokLogin.authorize() else { return }
                try await session.signInWithTikTok(code: grant.code, codeVerifier: grant.verifier,
                                                   storefront: storefront)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: - Apple

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let failure):
            // A user-cancelled sheet is not an error worth shouting about.
            guard (failure as? ASAuthorizationError)?.code != .canceled else { return }
            error = failure.localizedDescription
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken else {
                error = "Apple did not return an identity token. Try again."
                return
            }
            // The authorization code is one-time and only present on a fresh authorization. It
            // is the only way the server can get the Apple refresh token that DELETE /v1/me
            // revokes with (guideline 5.1.1(v)), so it must be sent here, not at deletion time.
            // ponytail: accounts created before this shipped have no stored Apple token and
            // stay unrevocable until they sign out and back in — not worth a forced re-auth.
            signIn(identityToken: String(decoding: tokenData, as: UTF8.self),
                   appleUserID: credential.user,
                   authorizationCode: credential.authorizationCode
                       .map { String(decoding: $0, as: UTF8.self) })
        }
    }

    private func signIn(identityToken: String, appleUserID: String, authorizationCode: String?) {
        isWorking = true
        error = nil
        Task {
            let code = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                try await session.signIn(identityToken: identityToken,
                                         appleUserID: appleUserID,
                                         authorizationCode: authorizationCode,
                                         inviteCode: code.isEmpty ? nil : code)
            } catch StashSessionError.codeRejected {
                // Only reachable with a non-empty code — the server accepts sign-ups without one.
                error = "That code was not accepted."
                showsCodeField = true
            } catch {
                self.error = error.localizedDescription
            }
            isWorking = false
        }
    }
}

#Preview {
    SignInView()
}
