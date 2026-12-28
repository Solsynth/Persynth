// PROTOTYPE iOS host bridge for personad + HealthKit provider.
//
// Add PersonadHost.swift, PersonadBinding.swift and HealthKitProvider.swift to
// the Runner target after adding Personadmobile.xcframework (see README.md).
// Wire the method channel in AppDelegate.swift (AppDelegate.snippet.swift).

import Foundation
import UIKit

final class PersonadHost {
    static let shared = PersonadHost()

    private let queue = DispatchQueue(label: "dev.solsynth.personad.host")
    private var started = false
    private var provider: HealthKitProvider?

    private init() {}

    /// Starts the embedded Go runtime and registers the HealthKit provider.
    /// Safe to call from application activation and background wake hooks.
    func start() -> Bool {
        return queue.sync {
            if started { return true }
            let configDir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("personad", isDirectory: true)
            try? FileManager.default.createDirectory(
                at: configDir, withIntermediateDirectories: true)
            let configPath = configDir.appendingPathComponent("config.json").path

            do {
                try PersonadBinding.start(configPath: configPath)
            } catch {
                NSLog("personad start failed: \(error.localizedDescription)")
                return false
            }
            started = true

            let healthProvider = HealthKitProvider()
            do {
                try healthProvider.start()
                provider = healthProvider
            } catch {
                NSLog("HealthKit provider start failed: \(error.localizedDescription)")
            }

            // Wait for runtime.json (loopback UI listener + token) before
            // registering the provider. Do this off the main thread.
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var runtime: String?
                var attempts = 0
                while runtime == nil && attempts < 50 {
                    runtime = PersonadBinding.runtimeJSON()
                    if runtime == nil {
                        Thread.sleep(forTimeInterval: 0.2)
                        attempts += 1
                    }
                }
                guard let active = self?.provider else { return }
                if PersonadBinding.registerProvider(
                    name: "healthkit", url: active.baseUrl, token: active.token) {
                    NSLog("healthkit provider registered with personad")
                }
            }
            return true
        }
    }

    func stop() {
        queue.sync {
            PersonadBinding.unregisterProvider(name: "healthkit")
            provider?.stop()
            provider = nil
            if started {
                PersonadBinding.stop()
                started = false
            }
        }
    }

    func runtimeJSON() -> String? {
        return PersonadBinding.runtimeJSON()
    }

    func statusJSON() -> String {
        return PersonadBinding.statusJSON()
    }
}
