//
//  NavigationRouter.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//

//
//  NavigationRouter.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//
/*
import SwiftUI

/// Central navigation hub used across the app.
///
/// ✅ @MainActor ensures all NavigationPath mutations are serialized on the main thread.
/// This prevents subtle SwiftUI retention / state weirdness and occasional path corruption.
@MainActor
final class NavigationRouter: ObservableObject {

    enum Route: Hashable {
        case deviceDetail(Device)
        case terminal(Device)
        case metrics(Device)
        case camera(Device)
        case remoteFileManager(Device)
        case noctuaPWM(Device)
        case sixfab(Device)
        case rpiInfo(Device)
        case addDevice
    }

    @Published var path = NavigationPath()

    // MARK: - Push helpers
    func goToDeviceDetail(_ device: Device)     { path.append(Route.deviceDetail(device)) }
    func goToTerminal(_ device: Device)         { path.append(Route.terminal(device)) }
    func goToMetrics(_ device: Device)          { path.append(Route.metrics(device)) }
    func goToCamera(_ device: Device)           { path.append(Route.camera(device)) }
    func goToRemoteFileManager(_ device: Device){ path.append(Route.remoteFileManager(device)) }
    func goToNoctuaPWM(_ device: Device)        { path.append(Route.noctuaPWM(device)) }
    func goToSixfab(_ device: Device)           { path.append(Route.sixfab(device)) }
    func goToRpiInfo(_ device: Device)          { path.append(Route.rpiInfo(device))}
    func goToAddDevice()                        { path.append(Route.addDevice) }
    
    
    // MARK: - Pop helpers (crash-proof)
    func pop() {
        guard path.count > 0 else {
            print("[Router][WARN] pop() ignored (path empty)")
            return
        }
        path.removeLast()
    }

    func popToRoot() {
        guard path.count > 0 else {
            print("[Router][WARN] popToRoot() ignored (path empty)")
            return
        }
        path.removeLast(path.count)
    }
}
*/

import SwiftUI

/// Central navigation hub used across the app.
///
/// `@MainActor` serializes every `NavigationPath` mutation on the UI actor.
@MainActor
final class NavigationRouter: ObservableObject {

    enum Route: Hashable {
        case deviceDetail(Device)
        case terminal(Device)
        case metrics(Device)
        case camera(Device)
        case remoteFileManager(Device)
        case noctuaPWM(Device)
        case sixfab(Device)
        case rpiInfo(Device)
        case rpiRelay(Device)
        case processes(Device)
        case addDevice
        case smsControl(Device)
    }

    @Published var path = NavigationPath()

    // MARK: - Push helpers

    func goToDeviceDetail(_ device: Device) {
        print("[Router][PUSH] deviceDetail device=\(device.name) id=\(device.id)")
        path.append(Route.deviceDetail(device))
    }

    func goToTerminal(_ device: Device) {
        print("[Router][PUSH] terminal device=\(device.name) id=\(device.id)")
        path.append(Route.terminal(device))
    }

    func goToSMSControl(_ device: Device) {
        print("[NavigationRouter] -> SMSControl " + "device=\(device.name) id=\(device.id)")
        path.append(Route.smsControl(device))
    }

    func goToMetrics(_ device: Device) {
        print("[Router][PUSH] metrics device=\(device.name) id=\(device.id)")
        path.append(Route.metrics(device))
    }

    func goToCamera(_ device: Device) {
        print("[Router][PUSH] camera device=\(device.name) id=\(device.id)")
        path.append(Route.camera(device))
    }

    func goToRemoteFileManager(_ device: Device) {
        print("[Router][PUSH] remoteFileManager device=\(device.name) id=\(device.id)")
        path.append(Route.remoteFileManager(device))
    }

    func goToNoctuaPWM(_ device: Device) {
        print("[Router][PUSH] noctuaPWM device=\(device.name) id=\(device.id)")
        path.append(Route.noctuaPWM(device))
    }

    func goToSixfab(_ device: Device) {
        print("[Router][PUSH] sixfab device=\(device.name) id=\(device.id)")
        path.append(Route.sixfab(device))
    }

    func goToRpiInfo(_ device: Device) {
        print("[Router][PUSH] rpiInfo device=\(device.name) id=\(device.id)")
        path.append(Route.rpiInfo(device))
    }
    
    func goToRpiRelay(_ device: Device) {
        print("[Router][PUSH] rpiInfo device=\(device.name) id=\(device.id)")
        path.append(Route.rpiRelay(device))
    }

    func goToProcesses(_ device: Device) {
        print(
            "[Router][PUSH] processes device=\(device.name) " +
            "id=\(device.id) webHost=\(device.webHost)"
        )
        path.append(Route.processes(device))
    }

    func goToAddDevice() {
        print("[Router][PUSH] addDevice")
        path.append(Route.addDevice)
    }

    // MARK: - Pop helpers

    func pop() {
        guard path.count > 0 else {
            print("[Router][WARN] pop() ignored; path is empty")
            return
        }

        print("[Router][POP] removing last route countBefore=\(path.count)")
        path.removeLast()
    }

    func popToRoot() {
        guard path.count > 0 else {
            print("[Router][WARN] popToRoot() ignored; path is empty")
            return
        }

        print("[Router][POP] popToRoot countBefore=\(path.count)")
        path.removeLast(path.count)
    }
}
