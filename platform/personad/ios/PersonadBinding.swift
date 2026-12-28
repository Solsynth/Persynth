// PROTOTYPE shim for the gomobile-generated Personadmobile.xcframework.
//
// After building the framework (LightBeam `scripts/build-personad-mobile.sh
// ios`) and adding it to the Runner target, check the generated
// Personadmobile.h for the exact Swift symbol names. gomobile normally exports
// package functions with the package title as prefix, e.g.
// PersonadmobileStart(configPath, &error), PersonadmobileStop(),
// PersonadmobileRuntimeJSON(), PersonadmobileStatusJSON(),
// PersonadmobileRegisterProvider(name, url, token).
//
// Replace the #if canImport(Personadmobile) branches below if the generated
// names differ; nothing else in the host depends on them.

import Foundation

enum PersonadBinding {
    static func start(configPath: String) throws {
        #if canImport(Personadmobile)
        var error: NSError?
        if !PersonadmobileStart(configPath, &error) {
            throw error ?? NSError(
                domain: "personad", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "personad failed to start"])
        }
        #else
        throw NSError(
            domain: "personad", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Personadmobile framework is not linked"])
        #endif
    }

    static func stop() {
        #if canImport(Personadmobile)
        PersonadmobileStop()
        #endif
    }

    static func runtimeJSON() -> String? {
        #if canImport(Personadmobile)
        let value = PersonadmobileRuntimeJSON()
        return value.isEmpty ? nil : value
        #else
        return nil
        #endif
    }

    static func statusJSON() -> String {
        #if canImport(Personadmobile)
        return PersonadmobileStatusJSON()
        #else
        return "{\"running\":false}"
        #endif
    }

    static func registerProvider(name: String, url: String, token: String) -> Bool {
        #if canImport(Personadmobile)
        var error: NSError?
        return PersonadmobileRegisterProvider(name, url, token, &error)
        #else
        return false
        #endif
    }

    static func unregisterProvider(name: String) {
        #if canImport(Personadmobile)
        PersonadmobileUnregisterProvider(name)
        #endif
    }
}
