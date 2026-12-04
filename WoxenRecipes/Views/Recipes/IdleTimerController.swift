import UIKit

/// Holder skærmen tændt, så længe mindst én visning har bedt om det.
///
/// En tæller i stedet for at sætte `isIdleTimerDisabled` direkte, så to
/// opskriftsdetaljer i hver sin fane ikke slår hinanden fra: når den ene
/// forsvinder, holdes skærmen stadig tændt for den anden.
@MainActor
enum IdleTimerController {
    private static var count = 0

    /// Kald, når en visning, der skal holde skærmen tændt, vises.
    static func acquire() {
        count += 1
        apply()
    }

    /// Kald præcis én gang for hvert `acquire()`, når visningen forsvinder.
    static func release() {
        count = max(count - 1, 0)
        apply()
    }

    /// Sætter tilstanden igen, fx når appen bliver aktiv (systemet kan have nulstillet den).
    static func reassert() {
        apply()
    }

    private static func apply() {
        let disabled = count > 0
        if UIApplication.shared.isIdleTimerDisabled != disabled {
            UIApplication.shared.isIdleTimerDisabled = disabled
        }
    }
}
