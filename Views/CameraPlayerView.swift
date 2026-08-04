//
//  CameraPlayerView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  CameraPlayerView.swift
//  SSHSwiftUIDemo
//

import AVFoundation
import SwiftUI
import UIKit

struct CameraPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(
        context: Context
    ) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(
        _ uiView: PlayerContainerView,
        context: Context
    ) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    static func dismantleUIView(
        _ uiView: PlayerContainerView,
        coordinator: Void
    ) {
        uiView.playerLayer.player = nil
    }
}

final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}
