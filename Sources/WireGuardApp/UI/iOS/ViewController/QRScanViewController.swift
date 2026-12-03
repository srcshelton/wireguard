// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import AVFoundation
import UIKit

protocol QRScanViewControllerDelegate: AnyObject {
    func addScannedQRCode(tunnelConfiguration: TunnelConfiguration, qrScanViewController: QRScanViewController, completionHandler: (() -> Void)?)
}

class QRScanViewController: UIViewController {
    weak var delegate: QRScanViewControllerDelegate?
    var captureSession: AVCaptureSession? = AVCaptureSession()
    let metadataOutput = AVCaptureMetadataOutput()
    private var finishing = false
    var previewLayer: AVCaptureVideoPreviewLayer?

    override func viewDidLoad() {
        super.viewDidLoad()

        title = tr("scanQRCodeViewTitle")
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelTapped))

        let tipLabel = UILabel()
        tipLabel.text = tr("scanQRCodeTipTitle")
        tipLabel.numberOfLines = 0
        tipLabel.font = .preferredFont(forTextStyle: .body)
        tipLabel.adjustsFontForContentSizeCategory = true
        tipLabel.textColor = .white
        tipLabel.textAlignment = .center

        let command = UILabel()
        command.text = "qrencode -t ansiutf8 < tunnel.conf"
        command.font = UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        command.adjustsFontForContentSizeCategory = true
        command.textColor = .white
        command.accessibilityIdentifier = "qr-command"
        command.setContentCompressionResistancePriority(.required, for: .horizontal)

        // Preserve the literal command at large text sizes and in narrow Split View.
        let scroll = UIScrollView()
        scroll.addSubview(command)
        scroll.semanticContentAttribute = .forceLeftToRight
        command.translatesAutoresizingMaskIntoConstraints = false
        let naturalWidth = scroll.widthAnchor.constraint(equalTo: command.widthAnchor)
        naturalWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            command.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            command.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            command.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            command.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            scroll.heightAnchor.constraint(equalTo: command.heightAnchor),
            naturalWidth
        ])

        let stack = UIStackView(arrangedSubviews: [tipLabel, scroll])
        stack.axis = .vertical
        stack.spacing = 3
        let tip = UIView()
        tip.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        tip.layer.cornerRadius = 12
        tip.layer.cornerCurve = .continuous
        tip.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        tip.insetsLayoutMarginsFromSafeArea = false
        view.addSubview(tip)
        tip.addSubview(stack)
        tip.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tip.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            tip.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            tip.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            tip.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: tip.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: tip.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: tip.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: tip.layoutMarginsGuide.bottomAnchor)
        ])

        guard let videoCaptureDevice = AVCaptureDevice.default(for: .video),
            let videoInput = try? AVCaptureDeviceInput(device: videoCaptureDevice),
            let captureSession = captureSession,
            captureSession.canAddInput(videoInput),
            captureSession.canAddOutput(metadataOutput) else {
                self.captureSession = nil
                return
        }

        captureSession.addInput(videoInput)
        captureSession.addOutput(metadataOutput)

        metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
        metadataOutput.metadataObjectTypes = [.qr]

        let previewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
        previewLayer.frame = view.layer.bounds
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.insertSublayer(previewLayer, at: 0)
        self.previewLayer = previewLayer
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if captureSession == nil && !finishing && presentedViewController == nil {
            scanDidEncounterError(title: tr("alertScanQRCodeCameraUnsupportedTitle"), message: tr("alertScanQRCodeCameraUnsupportedMessage"))
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        if captureSession?.isRunning == false {
            captureSession?.startRunning()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        if captureSession?.isRunning == true {
            captureSession?.stopRunning()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds

        if let connection = previewLayer?.connection {
            let currentDevice = UIDevice.current
            let orientation = currentDevice.orientation
            let previewLayerConnection = connection

            if previewLayerConnection.isVideoOrientationSupported {
                switch orientation {
                case .portrait:
                    previewLayerConnection.videoOrientation = .portrait
                case .landscapeRight:
                    previewLayerConnection.videoOrientation = .landscapeLeft
                case .landscapeLeft:
                    previewLayerConnection.videoOrientation = .landscapeRight
                case .portraitUpsideDown:
                    previewLayerConnection.videoOrientation = .portraitUpsideDown
                default:
                    previewLayerConnection.videoOrientation = .portrait

                }
            }
        }

        previewLayer?.frame = view.bounds
    }

    func scanDidComplete(withCode code: String) {
        let scannedTunnelConfiguration = try? TunnelConfiguration(fromWgQuickConfig: code, called: "Scanned")
        guard let tunnelConfiguration = scannedTunnelConfiguration else {
            scanDidEncounterError(title: tr("alertScanQRCodeInvalidQRCodeTitle"), message: tr("alertScanQRCodeInvalidQRCodeMessage"))
            return
        }

        let alert = UIAlertController(title: tr("alertScanQRCodeNamePromptTitle"), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: tr("actionCancel"), style: .cancel) { [weak self] _ in
            self?.dismissScanner()
        })
        let save = UIAlertAction(title: tr("actionSave"), style: .default) { [weak self, weak alert] _ in
            guard let title = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return }
            tunnelConfiguration.name = title
            if let self = self {
                self.delegate?.addScannedQRCode(tunnelConfiguration: tunnelConfiguration, qrScanViewController: self) {
                    self.dismissScanner()
                }
            }
        }
        save.isEnabled = false
        alert.addTextField { [weak save] field in
            field.addAction(UIAction { [weak field, weak save] _ in
                save?.isEnabled = !(field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }, for: .editingChanged)
        }
        alert.addAction(save)
        present(alert, animated: true)
    }

    func scanDidEncounterError(title: String, message: String) {
        guard !finishing else { return }
        finishing = true
        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alertController.addAction(UIAlertAction(title: tr("actionOK"), style: .default) { [weak self] _ in
            self?.dismissScanner()
        })
        present(alertController, animated: true)
        captureSession = nil
    }

    private func dismissScanner() {
        finishing = true
        (navigationController ?? self).presentingViewController?.dismiss(animated: true)
    }

    @objc func cancelTapped() {
        dismissScanner()
    }
}

extension QRScanViewController: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !finishing, presentedViewController == nil else { return }
        captureSession?.stopRunning()

        guard let metadataObject = metadataObjects.first,
            let readableObject = metadataObject as? AVMetadataMachineReadableCodeObject,
            let stringValue = readableObject.stringValue else {
                scanDidEncounterError(title: tr("alertScanQRCodeUnreadableQRCodeTitle"), message: tr("alertScanQRCodeUnreadableQRCodeMessage"))
                return
        }

        AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
        scanDidComplete(withCode: stringValue)
    }
}
