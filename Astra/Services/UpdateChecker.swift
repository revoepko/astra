import Foundation
import Security

#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
protocol UpdateChecking {
    var isUpdateCheckingAvailable: Bool { get }
    func checkForUpdates()
}

@MainActor
final class DisabledUpdateChecker: UpdateChecking {
    var isUpdateCheckingAvailable: Bool { false }

    func checkForUpdates() {}
}

@MainActor
enum LiveUpdateCheckerFactory {
    static func make() -> UpdateChecking {
        #if DEBUG
        return DisabledUpdateChecker()
        #elseif canImport(Sparkle)
        guard Bundle.main.isDeveloperIDSignedApplication else {
            return DisabledUpdateChecker()
        }

        return SparkleUpdateChecker()
        #else
        return DisabledUpdateChecker()
        #endif
    }
}

#if canImport(Sparkle)
@MainActor
final class SparkleUpdateChecker: UpdateChecking {
    private let updaterController: SPUStandardUpdaterController

    init() {
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    var isUpdateCheckingAvailable: Bool {
        updaterController.updater.canCheckForUpdates
    }

    func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }
}
#endif

private extension Bundle {
    var isDeveloperIDSignedApplication: Bool {
        guard let staticCode else { return false }

        var signingInformation: CFDictionary?
        let copyStatus = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &signingInformation
        )
        guard copyStatus == errSecSuccess,
              let information = signingInformation as? [String: Any],
              let certificates = information[kSecCodeInfoCertificates as String] as? [SecCertificate]
        else {
            return false
        }

        return certificates.contains { certificate in
            guard let subject = SecCertificateCopySubjectSummary(certificate) as String? else {
                return false
            }
            return subject.hasPrefix("Developer ID Application:")
        }
    }

    var staticCode: SecStaticCode? {
        var code: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &code)
        guard createStatus == errSecSuccess else { return nil }
        return code
    }
}
