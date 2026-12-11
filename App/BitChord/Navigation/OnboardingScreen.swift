import BitChordCore
import SwiftUI

/// First-run onboarding flow (ports `ui/onboarding/OnboardingScreen.kt`).
struct OnboardingScreen: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var step = 0
    @State private var nickname = ""

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.11, green: 0.08, blue: 0.18), Color.black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.white)
                    .accessibilityHidden(true)

                if step == 0 {
                    welcomeStep
                } else {
                    connectStep
                }
                Spacer()
            }
            .padding(28)
        }
        .preferredColorScheme(.dark)
        .onAppear { nickname = settings.listenTogetherNickname }
    }

    private var welcomeStep: some View {
        VStack(spacing: 18) {
            Text(L10n.onboardingTitle)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.onboardingNamePrompt)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                TextField(L10n.onboardingNameHint, text: $nickname)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.next)
                    .onSubmit { advanceFromName() }
                Text(L10n.onboardingNameFooter)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(.top, 8)

            Button(L10n.onboardingNext) {
                advanceFromName()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
        }
    }

    private var connectStep: some View {
        VStack(spacing: 18) {
            Text(L10n.onboardingConnectTitle)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            Text(L10n.onboardingConnectBody)
                .font(.body)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)

            Button {
                finishOnboarding()
                router.present(.googleSignIn)
            } label: {
                Text(L10n.onboardingSignInGoogle)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack(spacing: 16) {
                Button(L10n.onboardingBack) {
                    withAnimation { step = 0 }
                }
                .foregroundStyle(.white.opacity(0.8))

                Spacer()

                Button(L10n.onboardingSkipSignIn) {
                    finishOnboarding()
                }
                .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.top, 6)
        }
    }

    private func advanceFromName() {
        settings.listenTogetherNickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        withAnimation { step = 1 }
    }

    private func finishOnboarding() {
        settings.onboardingCompleted = true
        dismiss()
    }
}
