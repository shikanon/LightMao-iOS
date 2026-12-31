import AVFoundation
import CoreImage
import ImageIO
import SwiftUI
import Vision
import VisionKit

enum PairingQR {
    static func fromPhoto(_ data: Data) async throws -> String {
        guard data.count <= 32 * 1024 * 1024 else {
            throw LinkError.message("图片过大，请截取二维码后再试。")
        }
        // Limit the decoded image footprint even for very large screenshots.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3200
              ] as CFDictionary) else {
            throw LinkError.message("未能读取图片，请选择清晰的配对截图。")
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: picture)
        var values = [String]()
        if (try? handler.perform([request])) != nil {
            values = (request.results ?? []).compactMap(\.payloadStringValue)
        }
        // Core Image works on devices for which the Vision backend is unavailable.
        if values.isEmpty, let reader = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            values = reader.features(in: CIImage(cgImage: picture)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        }
        let codes = Set(values.filter { (try? Endpoint(code: $0)) != nil })
        guard codes.count < 2 else { throw LinkError.message("发现多个配对码，请裁剪图片后再试。") }
        guard let code = codes.first else {
            throw LinkError.message("没有找到配对二维码，请选择「手机遥控」中的二维码截图。")
        }
        return code
    }
}

struct ScannerSheet: View {
    let didScan: (String) -> Void
    @Environment(\.openURL) private var openURL
    @State private var available: Bool?
    @State private var denied = false

    var body: some View {
        NavigationStack {
            Group {
                if available == true {
                    ZStack(alignment: .bottom) {
                        CameraView(didScan: didScan, unavailable: { available = false })
                            .ignoresSafeArea(edges: .bottom)
                        Text("将电脑上的配对二维码放入取景框")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.vertical, 12).padding(.horizontal, 20)
                            .background(.black.opacity(0.6), in: Capsule())
                            .padding(.bottom, 32)
                    }
                } else if available == false {
                    ContentUnavailableView {
                        Label("无法使用相机", systemImage: "camera")
                    } description: {
                        Text(denied ? "请在系统设置中允许访问相机，或返回后从相册识别、粘贴配对码。" :
                                "当前设备无法扫码。请返回后从相册识别或粘贴配对码。")
                    } actions: {
                        if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Button("打开设置") { openURL(settings) }
                        }
                    }
                } else { ProgressView() }
            }
            .navigationTitle("扫描配对二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseSheet() } }
        }
        .task {
            guard DataScannerViewController.isSupported else { available = false; return }
            let authorized = await AVCaptureDevice.requestAccess(for: .video)
            denied = !authorized
            available = authorized && DataScannerViewController.isAvailable
        }
    }
}

private struct CameraView: UIViewControllerRepresentable {
    let didScan: (String) -> Void
    let unavailable: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                 qualityLevel: .balanced, recognizesMultipleItems: true,
                                                 isGuidanceEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() } catch { unavailable() }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let parent: CameraView
        private var finished = false
        init(parent: CameraView) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !finished else { return }
            let codes = allItems.compactMap { item -> String? in
                guard case .barcode(let bar) = item, let value = bar.payloadStringValue,
                      (try? Endpoint(code: value)) != nil else { return nil }
                return value
            }
            if codes.count == 1, let code = codes.first {
                finished = true
                dataScanner.stopScanning()
                parent.didScan(code)
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            parent.unavailable()
        }
    }
}
