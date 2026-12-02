import SwiftUI

@main struct MyApp: App {
    @State private var hasCompletedOnboarding = OnboardingState().hasCompletedOnboarding
    @State private var showIntro = OnboardingState().shouldShowIntro
    @State private var storeKitManager = StoreKitManager()

    var body: some Scene {
        WindowGroup {
            // Onboarding is built underneath the intro from the first frame, so
            // whatever it loads (and the entitlement refresh below) runs while
            // the intro plays — the intro never delays app readiness.
            ZStack {
                Group {
                    if hasCompletedOnboarding {
                        MainAppShellView(onSignOut: signOut)
                    } else {
                        OnboardingFlowView {
                            hasCompletedOnboarding = true
                        }
                    }
                }
                if showIntro {
                    IntroView {
                        OnboardingState().hasSeenIntro = true
                        withAnimation(.easeInOut(duration: IntroConfig.crossFade)) { showIntro = false }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
            // The app is light-only, so the status bar is dark — unreadable
            // on the intro's navy; hide it until the intro hands off.
            .statusBarHidden(showIntro)
            .environment(storeKitManager)
            .task {
                await storeKitManager.refreshEntitlements()
            }
        }
    }

    /// Demo-only reset: clears the local token and onboarding flags so the
    /// app restarts at signup, without reinstalling. Local state only — no
    /// backend call, no account deletion.
    private func signOut() {
        KeychainTokenStore().deleteToken()
        let state = OnboardingState()
        state.hasCompletedOnboarding = false
        state.didDeclinePaywall = false
        state.cachedEmailVerified = false
        hasCompletedOnboarding = false
    }
}
