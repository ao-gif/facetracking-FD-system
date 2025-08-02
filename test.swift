import SwiftUI
import ARKit
import ReplayKit
import CoreMotion
struct ContentView: View {
    @StateObject var coordinator = FaceTrackingCoordinator()
    @State private var isShareSheetPresented = false
    @State private var shareURL: URL?
    var body: some View {
        VStack {
            ARViewContainer(coordinator: coordinator)
                .edgesIgnoringSafeArea(.all)
            
            HStack {
                Button("開始") {
                    coordinator.start()
                }
                .padding()
                .background(Color.green)
                .foregroundColor(.white)
                .cornerRadius(10)
                
                Button("終了") {
                    coordinator.stop()
                    if let url = coordinator.prepareCSV() {
                        shareURL = url
                        isShareSheetPresented = true
                    }
                }
                .padding()
                .background(Color.red)
                .foregroundColor(.white)
                .cornerRadius(10)
            }
            .padding()
        }
        // ShareSheet表示
        .sheet(isPresented: $isShareSheetPresented) {
            if let url = shareURL {
                ShareSheet(activityItems: [url])
            }
        }
    }
}
struct ARViewContainer: UIViewRepresentable {
    let coordinator: FaceTrackingCoordinator
    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.delegate = coordinator
        view.session.delegate = coordinator
        guard ARFaceTrackingConfiguration.isSupported else {
            fatalError("このデバイスはARFaceTracking非対応")
        }
        let config = ARFaceTrackingConfiguration()
        config.isLightEstimationEnabled = true
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        
        return view
    }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}
class FaceTrackingCoordinator: NSObject, ObservableObject, ARSCNViewDelegate, ARSessionDelegate {
    private var isRecording = false
    // 1. ヘッダーにaccelNorm追加
    private var recordedData: [String] = ["timestamp,x,y,z,roll,pitch,yaw,accelX,accelY,accelZ,accelNorm"]
    private let motionManager = CMMotionManager()
        
    var initialTimestamp: TimeInterval? = nil
    var isFaceDetected: Bool = false
    private var latestAccelX: Double = 0
    private var latestAccelY: Double = 0
    private var latestAccelZ: Double = 0
    func start() {
        recordedData = ["timestamp,x,y,z,roll,pitch,yaw,accelX,accelY,accelZ,accelNorm"]
        isRecording = true
        initialTimestamp = Date().timeIntervalSince1970
        startAccelerometerUpdates()
        
        let recorder = RPScreenRecorder.shared()
        recorder.isMicrophoneEnabled = false
        recorder.startRecording { error in
            if let error = error {
                print("録画開始エラー: \(error.localizedDescription)")
            } else {
                print("録画開始")
            }
        }
    }
       
       func stop() {
           isRecording = false
           stopAccelerometerUpdates()
           
           RPScreenRecorder.shared().stopRecording { previewVC, error in
               if let error = error {
                   print("録画停止エラー: \(error.localizedDescription)")
                   return
               }
               DispatchQueue.main.async {
                   if let previewVC = previewVC,
                      let rootVC = UIApplication.shared.topViewController() {
                       previewVC.previewControllerDelegate = self
                       rootVC.present(previewVC, animated: true)
                   }
               }
           }
       }
       
       // 加速度計測開始
    private func startAccelerometerUpdates() {
        guard motionManager.isDeviceMotionAvailable else {
            print("DeviceMotionが利用できません")
            return
        }
        motionManager.deviceMotionUpdateInterval = 1.0 / 60.0 // 60Hz
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] data, error in
            guard let self = self, self.isRecording, let data = data else { return }
            self.latestAccelX = data.userAcceleration.x
            self.latestAccelY = data.userAcceleration.y
            self.latestAccelZ = data.userAcceleration.z
        }
    }
    private func stopAccelerometerUpdates() {
        motionManager.stopDeviceMotionUpdates()
    }
       // FaceTrackingの処理はそのまま
       var didReceiveFaceAnchorThisFrame = false
       var latestFaceTransform: simd_float4x4 = matrix_float4x4(0)
       func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
           let ts = Date().timeIntervalSince1970
           if initialTimestamp == nil {
               initialTimestamp = ts
           }
           let relativeTime = ts - (initialTimestamp ?? ts)
           guard isRecording else { return }
           didReceiveFaceAnchorThisFrame = false
           for anchor in anchors {
               guard let faceAnchor = anchor as? ARFaceAnchor else { continue }
               if faceAnchor.isTracked {
                   latestFaceTransform = faceAnchor.transform
                   didReceiveFaceAnchorThisFrame = true
               }
           }
       }
    
    
//    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
//        let ts = Date().timeIntervalSince1970
//        if initialTimestamp == nil {
//            initialTimestamp = ts
//        }
//        let relativeTime = ts - (initialTimestamp ?? ts)
//
//        guard isRecording else { return }
//
//        if let faceAnchor = anchors.compactMap({ $0 as? ARFaceAnchor }).first {
//            let t = faceAnchor.transform
//            let pos = SIMD3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
//            let rot = simd_quatf(t)
//            let euler = quaternionToEulerAngles(rot)
//            print(t.columns.3.x)
//
//            let line = "\(relativeTime),\(pos.x),\(pos.y),\(pos.z),\(euler.roll),\(euler.pitch),\(euler.yaw)"
//            recordedData.append(line)
//        }
//    }
    
    // 追跡状態を記録
 
    
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard isRecording else { return }
        let ts = Date().timeIntervalSince1970
        let relativeTime = ts - (initialTimestamp ?? ts)
        let transform = didReceiveFaceAnchorThisFrame ? latestFaceTransform : matrix_float4x4(0)
        let pos = SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        let rot = simd_quatf(transform)
        let euler = quaternionToEulerAngles(rot)
        let roll = radiansToDegreesZeroTo360(euler.roll)
        let pitch = radiansToDegreesZeroTo360(euler.pitch)
        let yaw = radiansToDegreesZeroTo360(euler.yaw)
        // ノルムの計算
        let accelNorm = sqrt(latestAccelX * latestAccelX +
                             latestAccelY * latestAccelY +
                             latestAccelZ * latestAccelZ)
        // データ記録
        let line = String(format: "%.3f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f",
                          relativeTime,
                          pos.x, pos.y, pos.z,
                          roll, pitch, yaw,
                          latestAccelX, latestAccelY, latestAccelZ,
                          accelNorm)
        recordedData.append(line)
        didReceiveFaceAnchorThisFrame = false
    }
    
    func radiansToDegreesZeroTo360(_ radians: Float) -> Float {
        var degrees = radians * 180 / .pi
        if degrees < 0 {
            degrees += 360
        }
        return degrees
    }
    
    func quaternionToEulerAngles(_ q: simd_quatf) -> (roll: Float, pitch: Float, yaw: Float) {
        let x = q.vector.x
        let y = q.vector.y
        let z = q.vector.z
        let w = q.vector.w
        // roll (x軸周り)
        let sinr_cosp = 2 * (w * x + y * z)
        let cosr_cosp = 1 - 2 * (x * x + y * y)
        let roll = atan2(sinr_cosp, cosr_cosp)
        // pitch (y軸周り)
        let sinp = 2 * (w * y - z * x)
        let pitch: Float
        if abs(sinp) >= 1 {
            pitch = copysign(.pi / 2, sinp) // 90度にクランプ
        } else {
            pitch = asin(sinp)
        }
        // yaw (z軸周り)
        let siny_cosp = 2 * (w * z + x * y)
        let cosy_cosp = 1 - 2 * (y * y + z * z)
        let yaw = atan2(siny_cosp, cosy_cosp)
        return (roll, pitch, yaw)
    }
    /// CSVファイル作成してURL返す。失敗したらnil
    func prepareCSV() -> URL? {
            let fileName = "FaceTrackingData_\(Int(Date().timeIntervalSince1970)).csv"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            let csvText = recordedData.joined(separator: "\n")
            do {
                try csvText.write(to: url, atomically: true, encoding: .utf8)
                print("CSV保存成功: \(url.path)")
                return url
            } catch {
                print("CSV保存エラー: \(error)")
                return nil
            }
        }
}
extension FaceTrackingCoordinator: RPPreviewViewControllerDelegate {
    func previewControllerDidFinish(_ previewController: RPPreviewViewController) {
        previewController.dismiss(animated: true)
    }
}
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    let applicationActivities: [UIActivity]? = nil
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
extension UIApplication {
    func topViewController(base: UIViewController? = nil) -> UIViewController? {
        let base = base ?? connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?.rootViewController
        if let nav = base as? UINavigationController {
            return topViewController(base: nav.visibleViewController)
        }
        if let tab = base as? UITabBarController {
            if let selected = tab.selectedViewController {
                return topViewController(base: selected)
            }
        }
        if let presented = base?.presentedViewController {
            return topViewController(base: presented)
        }
        return base
    }
}
#Preview {
    ContentView()
}

