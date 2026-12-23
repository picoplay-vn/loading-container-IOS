import SwiftUI
import UIKit

/// Wrapper cho UIActivityViewController để chia sẻ 1 hoặc nhiều ảnh JPEG với tên file chuẩn.
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
