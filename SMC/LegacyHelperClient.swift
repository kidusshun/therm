//
//  AppDelegate.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 28.05.2019.
//  Copyright © 2019 Serhiy Mytrovtsiy. All rights reserved.
//

// Upstream helper client, retained only for mocked regression tests. Not in the Therm build.
import Cocoa
import ServiceManagement

public enum SMCHelperInstallState {
    case enabled
    case requiresApproval
    case failed
}

public class SMCHelper {
    public static let shared = SMCHelper()

    private let id = AppIdentity.helperIdentifier
    private let plistName = AppIdentity.helperIdentifier + ".plist"

    public var isInstalled: Bool {
        if #available(macOS 13, *) {
            return SMAppService.daemon(plistName: self.plistName).status == .enabled
        }
        return self.legacyIsInstalled
    }

    public var requiresApproval: Bool {
        if #available(macOS 13, *) {
            return SMAppService.daemon(plistName: self.plistName).status == .requiresApproval
        }
        return false
    }

    public func openLoginItems() {
        if #available(macOS 13, *) {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private var legacyIsInstalled: Bool {
        syncShell("ls /Library/PrivilegedHelperTools/").contains(self.id)
    }

    private var connection: NSXPCConnection? = nil

    public func setFanSpeed(_ id: Int, speed: Int) {
        guard let helper = self.helper(nil) else { return }
        helper.setFanSpeed(id: id, value: speed) { result in
            if let result, !result.isEmpty {
                NSLog("set fan speed: \(result)")
            }
        }
    }

    public func setFanMode(_ id: Int, mode: Int) {
        guard let helper = self.helper(nil) else { return }
        helper.setFanMode(id: id, mode: mode) { result in
            if let result, !result.isEmpty {
                NSLog("set fan mode: \(result)")
            }
        }
    }

    public func resetFanControl() {
        guard let helper = self.helper(nil) else { return }
        helper.resetFanControl { _ in }
    }

    public func isActive() -> Bool {
        return self.connection != nil
    }

    public func checkForUpdate() {
        if #available(macOS 13, *) {
            self.cleanupLegacyInstall()
            let status = SMAppService.daemon(plistName: self.plistName).status
            guard status == .enabled else {
                print("SMC helper update check skipped: service status \(status.rawValue) for \(Bundle.main.bundleURL.path)")
                return
            }
        }

        let helperURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/com.kidusshun.Therm.SMC.Helper")
        guard let helperBundleInfo = CFBundleCopyInfoDictionaryForURL(helperURL as CFURL) as? [String: Any],
              let helperVersion = helperBundleInfo["CFBundleShortVersionString"] as? String else {
            print("SMC helper update check skipped: cannot read bundled helper version at \(helperURL.path)")
            return
        }
        guard let helper = self.helper(nil) else {
            print("SMC helper update check skipped: helper proxy unavailable")
            return
        }

        helper.version { installedHelperVersion in
            guard installedHelperVersion != helperVersion else { return }
            print("new version of SMC helper is detected (\(installedHelperVersion) -> \(helperVersion)), going to update...")
            self.reinstall()
        }
    }

    private func reinstall() {
        let completion: (SMCHelperInstallState) -> Void = { state in
            if case .enabled = state {
                print("the new version of SMC helper was successfully installed")
            } else {
                print("error when installing a new version of the SMC helper")
            }
        }

        self.uninstall(silent: true) { success in
            guard success else { return }
            self.install(completion: completion)
        }
    }

    public func install(completion: @escaping (_ state: SMCHelperInstallState) -> Void) {
        if #available(macOS 13, *) {
            self.cleanupLegacyInstall()
            let service = SMAppService.daemon(plistName: self.plistName)
            if service.status == .enabled {
                completion(.enabled)
                return
            }

            do {
                try service.register()
            } catch {
                print("failed to register SMC helper daemon: \(error.localizedDescription)")
                if service.status == .requiresApproval {
                    print("SMC helper requires approval in System Settings > Login Items")
                    completion(.requiresApproval)
                    return
                }
                print("resetting and retrying")
                try? service.unregister()
                do {
                    try service.register()
                } catch {
                    print("failed to register SMC helper daemon after reset: \(error.localizedDescription)")
                    if service.status == .requiresApproval {
                        print("SMC helper requires approval in System Settings > Login Items")
                        completion(.requiresApproval)
                        return
                    }
                    completion(.failed)
                    return
                }
            }

            switch service.status {
            case .enabled:
                completion(.enabled)
            case .requiresApproval:
                print("SMC helper requires approval in System Settings > Login Items")
                completion(.requiresApproval)
            default:
                completion(.failed)
            }

            return
        }

        self.installLegacy(completion: completion)
    }

    @available(macOS 13, *)
    private func cleanupLegacyInstall() {
        guard self.legacyIsInstalled, let helper = self.helper(nil) else { return }
        print("legacy SMC helper detected, removing it before registering the SMAppService daemon")
        helper.uninstall()
        self.connection?.invalidate()
        self.connection = nil
    }

    private func installLegacy(completion: @escaping (_ state: SMCHelperInstallState) -> Void) {
        var authRef: AuthorizationRef?
        var authStatus = AuthorizationCreate(nil, nil, [.preAuthorize], &authRef)

        guard authStatus == errAuthorizationSuccess else {
            print("Unable to get a valid empty authorization reference to load Helper daemon")
            completion(.failed)
            return
        }

        let authItem = kSMRightBlessPrivilegedHelper.withCString { authorizationString in
            AuthorizationItem(name: authorizationString, valueLength: 0, value: nil, flags: 0)
        }

        let pointer = UnsafeMutablePointer<AuthorizationItem>.allocate(capacity: 1)
        pointer.initialize(to: authItem)

        defer {
            pointer.deinitialize(count: 1)
            pointer.deallocate()
        }

        var authRights = AuthorizationRights(count: 1, items: pointer)

        let flags: AuthorizationFlags = [.interactionAllowed, .extendRights, .preAuthorize]
        authStatus = AuthorizationCreate(&authRights, nil, flags, &authRef)

        guard authStatus == errAuthorizationSuccess else {
            print("Unable to get a valid loading authorization reference to load Helper daemon")
            completion(.failed)
            return
        }

        var error: Unmanaged<CFError>?
        if SMJobBless(kSMDomainSystemLaunchd, "com.kidusshun.Therm.SMC.Helper" as CFString, authRef, &error) == false {
            let blessError = error!.takeRetainedValue() as Error
            print("Error while installing the Helper: \(blessError.localizedDescription)")
            completion(.failed)
            return
        }

        AuthorizationFree(authRef!, [])
        completion(.enabled)
    }

    private func helperConnection() -> NSXPCConnection? {
        guard self.connection == nil else {
            return self.connection
        }

        let connection = NSXPCConnection(machServiceName: "com.kidusshun.Therm.SMC.Helper", options: .privileged)
        connection.exportedObject = self
        connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.invalidationHandler = { [weak self] in
            self?.connection?.invalidationHandler = nil
            OperationQueue.main.addOperation { [weak self] in
                self?.connection = nil
            }
        }

        self.connection = connection
        self.connection?.resume()

        return self.connection
    }

    private func helper(_ completion: ((Bool) -> Void)?) -> HelperProtocol? {
        guard let helper = self.helperConnection() else {
            completion?(false)
            return nil
        }
        guard let service = helper.remoteObjectProxyWithErrorHandler({ error in
            print(error)
            completion?(false)
        }) as? HelperProtocol else {
            completion?(false)
            return nil
        }

        service.setSMCPath(Bundle.main.path(forResource: "smc", ofType: nil)!)

        return service
    }

    private func restoreFanModes(completion: @escaping (Bool) -> Void) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.restoreFanModes(completion: completion) }
            return
        }
        guard let count = SMC.shared.getValue("FNum"), count > 0 else {
            completion(true)
            return
        }
        let ids = Array(0..<Int(count))
        var pending = Set(ids)
        var success = true
        let finish: (Int, Bool) -> Void = { id, restored in
            DispatchQueue.main.async {
                // An XPC error and a late reply must count as only one result.
                guard pending.remove(id) != nil else { return }
                success = success && restored
                if pending.isEmpty { completion(success) }
            }
        }
        for id in ids {
            guard let helper = self.helper({ connected in
                if !connected { finish(id, false) }
            }) else { continue }
            helper.setFanMode(id: id, mode: FanMode.automatic.rawValue) { result in
                finish(id, result != nil)
            }
        }
    }

    public func uninstall(silent: Bool = false, completion: @escaping (Bool) -> Void = { _ in }) {
        self.restoreFanModes { restored in
            guard restored else {
                print("failed to restore fan modes; SMC helper was not removed")
                completion(false)
                return
            }
            if #available(macOS 13, *) {
                SMAppService.daemon(plistName: self.plistName).unregister { error in
                    DispatchQueue.main.async {
                        if let error {
                            print("failed to unregister SMC helper daemon: \(error.localizedDescription)")
                            completion(false)
                            return
                        }
                        self.connection?.invalidate()
                        self.connection = nil
                        if !silent {
                            NotificationCenter.default.post(name: .fanHelperState, object: nil, userInfo: ["state": false])
                        }
                        completion(true)
                    }
                }
                return
            }
            guard let helper = self.helper(nil) else {
                completion(false)
                return
            }
            helper.uninstall()
            if !silent {
                NotificationCenter.default.post(name: .fanHelperState, object: nil, userInfo: ["state": false])
            }
            completion(true)
        }
    }
}
