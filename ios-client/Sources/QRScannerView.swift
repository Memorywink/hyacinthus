import AVFoundation
import SwiftUI

/// 内嵌相机预览的扫码组件，用于动态二维码签到。
struct QRScannerView: View {
    let title: String
    let status: String
    let onCode: (String) -> Void
    let onClose: () -> Void

    @StateObject private var model = ScannerModel()

    var body: some View {
        ZStack {
            CameraPreview(session: model.session, cameraReady: model.cameraReady)
                .ignoresSafeArea()
            VStack {
                HStack {
                    Text(title)
                        .font(.system(size: 20, weight: .bold))
                    Spacer()
                    Button("关闭") { onClose() }
                        .font(.system(size: 15, weight: .medium))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(.ultraThinMaterial)

                Spacer()

                Text(model.hint.isEmpty ? status : model.hint)
                    .font(.system(size: 14))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 48)
            }
        }
        .onAppear { model.start(onCode: onCode) }
        .onDisappear { model.stop() }
    }
}

final class ScannerModel: NSObject, ObservableObject, AVCaptureMetadataOutputObjectsDelegate {
    @Published var hint = ""
    /// 相机真正开始出图后置位，UI 借此重建预览层的旋转协调器。
    @Published var cameraReady = false
    let session = AVCaptureSession()

    private var configured = false
    private var onCode: ((String) -> Void)?
    private var lastValue = ""

    func start(onCode: @escaping (String) -> Void) {
        self.onCode = onCode
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        self.configure()
                    } else {
                        self.hint = "需要相机权限才能扫码"
                    }
                }
            }
        default:
            hint = "需要相机权限才能扫码"
        }
    }

    func stop() {
        if session.isRunning { session.stopRunning() }
    }

    private func configure() {
        if configured {
            if !session.isRunning { session.startRunning() }
            cameraReady = true
            return
        }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            hint = "相机不可用"
            return
        }
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        session.commitConfiguration()
        configured = true
        session.startRunning()
        cameraReady = true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue, value != lastValue else { return }
        lastValue = value
        hint = "已识别二维码"
        onCode?(value)
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let cameraReady: Bool

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.attach(session)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.attach(session)
        uiView.updateRotation()
    }

        /// iOS 17+ 用系统 RotationCoordinator 计算预览方向并持续跟随屏幕旋转；
        /// iOS 16 回退为「设备方向通知 + videoOrientation」方案。
        /// coordinator 以 Any 持有：RotationCoordinator 类型本身仅 iOS 17 可用，
        /// 存属性直接声明会在 deploymentTarget=16 下编译报错。
        final class PreviewView: UIView {
            override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
            private var previewLayer: AVCaptureVideoPreviewLayer {
                layer as! AVCaptureVideoPreviewLayer
            }

            private var rotationCoordinator: Any?
            private var rotationObservation: NSKeyValueObservation?
            private var orientationObserver: NSObjectProtocol?

            func attach(_ session: AVCaptureSession) {
                if previewLayer.session !== session {
                    previewLayer.session = session
                }
                previewLayer.videoGravity = .resizeAspectFill
                ensureCoordinator()
                updateRotation()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                ensureCoordinator()
                updateRotation()
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                ensureCoordinator()
                updateRotation()
            }

            deinit {
                if let orientationObserver {
                    NotificationCenter.default.removeObserver(orientationObserver)
                }
            }

            /// 相机输入加入后才有设备可用；相机启动会触发一次 SwiftUI 刷新，届时补建。
            private func ensureCoordinator() {
                guard let device = previewLayer.session?.inputs
                          .compactMap({ ($0 as? AVCaptureDeviceInput)?.device }).first
                else { return }
                if #available(iOS 17.0, *) {
                    if rotationCoordinator == nil {
                        let coordinator = AVCaptureDevice.RotationCoordinator(device: device,
                                                                              previewLayer: previewLayer)
                        rotationCoordinator = coordinator
                        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,
                                                                  options: [.initial, .new]) { [weak self] _, _ in
                            DispatchQueue.main.async { self?.updateRotation() }
                        }
                    }
                } else if orientationObserver == nil {
                    orientationObserver = NotificationCenter.default.addObserver(
                        forName: UIDevice.orientationDidChangeNotification,
                        object: nil, queue: .main) { [weak self] _ in
                        self?.updateRotation()
                    }
                }
            }

            func updateRotation() {
                guard let connection = previewLayer.connection else { return }
                if #available(iOS 17.0, *),
                   let coordinator = rotationCoordinator as? AVCaptureDevice.RotationCoordinator {
                    let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                    if connection.isVideoRotationAngleSupported(angle) {
                        connection.videoRotationAngle = angle
                    }
                } else if connection.isVideoOrientationSupported {
                    let orientation = AVCaptureVideoOrientation(deviceOrientation: UIDevice.current.orientation)
                    if orientation != connection.videoOrientation {
                        connection.videoOrientation = orientation
                    }
                }
            }
        }
    }

    /// iOS 16 兼容：UIDevice 方向映射为相机视频方向。
    /// 用 UIDeviceOrientation（全版本可用），避免 UIDevice.Orientation（iOS 17+ 类型别名）在 target=16 下编译失败。
    extension AVCaptureVideoOrientation {
        init(deviceOrientation: UIDeviceOrientation) {
            switch deviceOrientation {
            case .portrait: self = .portrait
            case .portraitUpsideDown: self = .portraitUpsideDown
            case .landscapeLeft: self = .landscapeLeft
            case .landscapeRight: self = .landscapeRight
            default: self = .portrait
            }
        }
    }
