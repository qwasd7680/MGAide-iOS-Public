import SwiftUI
import AVFoundation

struct ScannerView: UIViewControllerRepresentable {
	var didFindCode: (String) -> Void
	func makeUIViewController(context: Context) -> ScannerViewController {
		let controller = ScannerViewController(); controller.delegate = context.coordinator; return controller
	}
	func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {}
	func makeCoordinator() -> Coordinator { Coordinator(didFindCode: didFindCode) }

	class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
		var didFindCode: (String) -> Void
		private var hasScanned = false
		init(didFindCode: @escaping (String) -> Void) { self.didFindCode = didFindCode }
		func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
			guard !hasScanned, let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
			hasScanned = true
			AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
			DispatchQueue.main.async { self.didFindCode(code) }
		}
	}
}
