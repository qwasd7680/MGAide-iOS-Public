import UIKit
import AVFoundation

class ScannerViewController: UIViewController {
	var session: AVCaptureSession!, previewLayer: AVCaptureVideoPreviewLayer!
	weak var delegate: AVCaptureMetadataOutputObjectsDelegate?
	private let sessionQueue = DispatchQueue(label: "com.example.camera.sessionQueue")
	override func viewDidLoad() { super.viewDidLoad(); view.backgroundColor = .black; setupSession() }
	private func setupSession() {
		session = AVCaptureSession()
		let metadataOutput = AVCaptureMetadataOutput()
		guard let device = AVCaptureDevice.default(for: .video),
			  let input = try? AVCaptureDeviceInput(device: device),
			  session.canAddInput(input) else { return }
		session.addInput(input)
		guard session.canAddOutput(metadataOutput) else { return }
		session.addOutput(metadataOutput)
		metadataOutput.setMetadataObjectsDelegate(delegate, queue: .main)
		metadataOutput.metadataObjectTypes = [.qr, .ean13, .code128]
		previewLayer = AVCaptureVideoPreviewLayer(session: session)
		previewLayer.frame = view.layer.bounds; previewLayer.videoGravity = .resizeAspectFill
		view.layer.addSublayer(previewLayer)
		sessionQueue.async { self.session.startRunning() }
	}
	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		sessionQueue.async { if self.session?.isRunning == true { self.session.stopRunning() } }
	}
	override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); previewLayer?.frame = view.layer.bounds }
}
