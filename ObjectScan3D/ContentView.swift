import SwiftUI
import RealityKit

struct ContentView: View {
    private var captureSupported: Bool {
        ObjectCaptureSession.isSupported
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 80, weight: .light))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)

                Text("ObjectScan 3D")
                    .font(.largeTitle.bold())

                Text("Native object scanning and CAD export")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Label(
                    captureSupported
                        ? "Object Capture is available on this device"
                        : "Object Capture is not available on this device",
                    systemImage: captureSupported ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .foregroundStyle(captureSupported ? .green : .orange)
                .multilineTextAlignment(.center)
                .padding()

                Text("Version 0.0.1 — build and device compatibility test")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("ObjectScan")
        }
    }
}

#Preview {
    ContentView()
}
