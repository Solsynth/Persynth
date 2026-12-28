// Merge into ios/Snya/AppDelegate.swift (prototype).
import UIKit
import Flutter

@main
@objc class AppDelegate: FlutterAppDelegate {
    private var personadChannel: FlutterMethodChannel?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        GeneratedPluginRegistrant.register(with: self)

        if let controller = window?.rootViewController as? FlutterViewController {
            let channel = FlutterMethodChannel(
                name: "snya/personad",
                binaryMessenger: controller.binaryMessenger)
            channel.setMethodCallHandler { call, result in
                switch call.method {
                case "start":
                    result(PersonadHost.shared.start())
                case "stop":
                    PersonadHost.shared.stop()
                    result(true)
                case "runtime":
                    result(PersonadHost.shared.runtimeJSON())
                case "status":
                    result(PersonadHost.shared.statusJSON())
                default:
                    result(FlutterMethodNotImplemented)
                }
            }
            personadChannel = channel
            // Optional: start on launch when the user has opted in to the
            // local daemon. The iOS host is not always-on; see README.md.
            _ = PersonadHost.shared.start()
        }
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
}
