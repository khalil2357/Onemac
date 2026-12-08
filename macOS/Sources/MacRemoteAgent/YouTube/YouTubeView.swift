import SwiftUI
import WebKit

public struct YouTubeView: View {
    @ObservedObject var coordinator: YouTubeCoordinator

    public init(coordinator: YouTubeCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ZStack(alignment: .top) {
            YouTubeWebViewRepresentable(webView: coordinator.webView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            if let err = coordinator.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("Retry") {
                        coordinator.reload()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(12)
            }
        }
        .onAppear {
            coordinator.loadInitialIfNeeded()
        }
        .sheet(isPresented: Binding(
            get: { coordinator.popupWebView != nil },
            set: { if !$0 { coordinator.popupWebView = nil } }
        )) {
            if let popup = coordinator.popupWebView {
                VStack(spacing: 0) {
                    HStack {
                        Text("Google Account Sign-In")
                            .font(.headline)
                        Spacer()
                        Button("Done") {
                            coordinator.popupWebView = nil
                            coordinator.reload()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    Divider()
                    YouTubeWebViewRepresentable(webView: popup)
                }
                .frame(width: 520, height: 640)
            }
        }
    }
}

private struct YouTubeWebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        webView.translatesAutoresizingMaskIntoConstraints = false
        if webView.superview !== container {
            webView.removeFromSuperview()
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
