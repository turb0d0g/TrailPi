//
//  DeviceDetailViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/25.
//
//  DeviceDetailViewModel.swift
//  SSHSwiftUIDemo
//

import Foundation
import SwiftUI

@MainActor
final class DeviceDetailViewModel: ObservableObject {

    private var arcToken: ARCTracker.Token?
    
    // MARK: - Published

    @Published var device: Device

    // MARK: - Navigation

    private weak var router: NavigationRouter?

    // MARK: - Debug / ARC

    let instanceID: String = UUID().uuidString
    private let debugLabel: String

    // MARK: - Factory

    static func placeholder(device: Device) -> DeviceDetailViewModel {
        DeviceDetailViewModel(device: device, router: nil)
    }

    // MARK: - Init

    init(device: Device, router: NavigationRouter?) {
        self.device = device
        self.router = router
        self.debugLabel = device.name.isEmpty ? device.host : device.name

        let obj: AnyObject = self
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.arcToken = await ARCTracker.shared.registerToken(
                self,
                note: String(reflecting: type(of: self)),
                expectedLifetime: .transient
            )
        }

        if let router {
            print("[DeviceDetailVM] init device=\(debugLabel) instanceID=\(instanceID) routerOID=\(ObjectIdentifier(router))")
        } else {
            print("[DeviceDetailVM] init device=\(debugLabel) instanceID=\(instanceID) routerOID=nil (placeholder)")
        }
    }

    deinit {
        print("[DEINIT] DeviceDetailViewModel device=\(debugLabel) instanceID=\(instanceID)")
        
        let token = arcToken
        print("[DEINIT] DeviceDetailViewModel device=\(debugLabel) instanceID=\(instanceID)")
        
        if let token {
            Task {
                await ARCTracker.shared.unregister(token: token)
            }
        }
    }


    // MARK: - Router attach

    func attachRouterIfNeeded(_ realRouter: NavigationRouter) {
        if let existing = router, ObjectIdentifier(existing) == ObjectIdentifier(realRouter) {
            return
        }

        self.router = realRouter
        print("[DeviceDetailVM] router attached device=\(debugLabel) instanceID=\(instanceID) routerOID=\(ObjectIdentifier(realRouter))")
    }

    // MARK: - Convenience

    var displayName: String { debugLabel }

    // MARK: - Navigation actions

    func openShell() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openShell ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> Terminal device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToTerminal(device)
    }

    func openMetrics() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openMetrics ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> RPi Metrics device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToMetrics(device)
    }

    func openCamera() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openCamera ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> Camera device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToCamera(device)
    }

    func openSixfab() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openSixfab ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> Sixfab device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToSixfab(device)
    }

    func openFileManager() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openFileManager ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> File Manager device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToRemoteFileManager(device)
    }

    func openNoctuaPWM() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openNoctuaPWM ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> Noctua PWM device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToNoctuaPWM(device)
    }
    
    func openRpiInfo() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openRpiInfo ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> OpenRpiInfo device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToRpiInfo(device)
    }
    
    func openRPiRelay() {
        guard let router else {
            print("[DeviceDetailVM][WARN] router=nil openRpiInfo ignored device=\(debugLabel) instanceID=\(instanceID)")
            return
        }

        print("[DeviceDetailVM] -> OpenRpiRelay device=\(debugLabel) routerOID=\(ObjectIdentifier(router))")
        router.goToRpiRelay(device)
    }
    
    // MARK: - Processes Navigation

    func openProcesses() {
        print(
            "[DeviceDetailViewModel][Navigation] " +
            "Opening ProcessesView " +
            "deviceID=\(device.id) " +
            "deviceName=\(device.name) " +
            "host=\(device.host)"
        )
        router?.goToProcesses(device)
    }
    
    func openSMSControl() {
        guard let router else {
            print(
                "[DeviceDetailVM][WARN] " +
                "router=nil openSMSControl ignored " +
                "device=\(debugLabel) " +
                "instanceID=\(instanceID)"
            )
            return
        }

        print(
            "[DeviceDetailVM] -> SMS Emergency Control " +
            "device=\(debugLabel) " +
            "routerOID=\(ObjectIdentifier(router))"
        )

        router.goToSMSControl(device)
    }
}
