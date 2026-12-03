import SwiftUI
import UniformTypeIdentifiers
import UIKit

final class ShareViewController: UIViewController {
  private var hosted: UIHostingController<AnyView>?
  private var loadTask: Task<Void, Never>?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    embed(AnyView(ShareLoadingView { self.finish(openApp: false) }))
    loadTask = Task { await bootstrap() }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    loadTask?.cancel()
  }

  private func bootstrap() async {
    do {
      let images = try await loadSharedImages()
      try Task.checkCancellation()
      guard !images.isEmpty else { throw ShareError.noImage }
      await MainActor.run {
        embed(AnyView(ShareChooserView(
          images: images,
          onTrain: { [weak self] in
            self?.embed(AnyView(ShareTrainView(images: images) { openApp in
              self?.finish(openApp: openApp, path: "train")
            }))
          },
          onMatchDone: { [weak self] openApp in
            self?.finish(openApp: openApp, path: "match")
          },
          onCancel: { [weak self] in
            self?.finish(openApp: false)
          }
        )))
      }
    } catch is CancellationError {
      finish(openApp: false)
    } catch {
      await MainActor.run {
        embed(AnyView(ShareErrorView(message: error.localizedDescription) { [weak self] in
          self?.finish(openApp: false)
        }))
      }
    }
  }

  private func finish(openApp: Bool = true, path: String = "train") {
    loadTask?.cancel()
    let complete: () -> Void = { [weak self] in
      self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
    guard openApp, let url = URL(string: "arkadmin://\(path)") else {
      complete()
      return
    }
    // Jump back to Ark Admin after share.
    let opened = openURL(url)
    if !opened {
      extensionContext?.open(url) { _ in complete() }
    } else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        complete()
      }
    }
  }

  @discardableResult
  private func openURL(_ url: URL) -> Bool {
    var responder: UIResponder? = self
    while let r = responder {
      if let app = r as? UIApplication {
        app.open(url, options: [:], completionHandler: nil)
        return true
      }
      // UIApplication may not be in the responder chain inside extensions — try perform Selector.
        if r.responds(to: #selector(UIApplication.openURL(_:))), !(r is UIApplication) {
        // fall through
      }
      responder = r.next
    }
    // Share extension: open via extension context when available.
    if let ctx = extensionContext {
      ctx.open(url, completionHandler: nil)
      return true
    }
    return false
  }

  private func embed(_ root: AnyView) {
    hosted?.willMove(toParent: nil)
    hosted?.view.removeFromSuperview()
    hosted?.removeFromParent()
    let host = UIHostingController(rootView: root)
    addChild(host)
    host.view.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(host.view)
    NSLayoutConstraint.activate([
      host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      host.view.topAnchor.constraint(equalTo: view.topAnchor),
      host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    host.didMove(toParent: self)
    hosted = host
  }

  private func loadSharedImages() async throws -> [UIImage] {
    guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
      throw ShareError.noImage
    }
    var images: [UIImage] = []
    let types: [UTType] = [.image, .jpeg, .png, .heic, .heif, .fileURL, .data]
    for item in items {
      guard let attachments = item.attachments else { continue }
      for provider in attachments {
        var loaded = false
        for type in types where provider.hasItemConformingToTypeIdentifier(type.identifier) {
          if let img = try? await loadImage(from: provider, type: type) {
            images.append(img)
            loaded = true
            break
          }
        }
        if !loaded {
          if let img = try? await loadUIImageObject(from: provider) {
            images.append(img)
          }
        }
        if images.count >= 10 { break }
      }
      if images.count >= 10 { break }
    }
    return images
  }

  private func loadImage(from provider: NSItemProvider, type: UTType) async throws -> UIImage? {
    if type == .fileURL {
      let url: URL = try await withCheckedThrowingContinuation { cont in
        provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, error in
          if let error { cont.resume(throwing: error); return }
          if let url = item as? URL {
            cont.resume(returning: url)
          } else if let data = item as? Data, let u = URL(dataRepresentation: data, relativeTo: nil) {
            cont.resume(returning: u)
          } else {
            cont.resume(throwing: ShareError.noImage)
          }
        }
      }
      let accessed = url.startAccessingSecurityScopedResource()
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return nil }
      return img
    }

    let data: Data = try await withCheckedThrowingContinuation { cont in
      provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
        if let error { cont.resume(throwing: error); return }
        guard let data else {
          cont.resume(throwing: ShareError.noImage)
          return
        }
        cont.resume(returning: data)
      }
    }
    return UIImage(data: data)
  }

  private func loadUIImageObject(from provider: NSItemProvider) async throws -> UIImage? {
    try await withCheckedThrowingContinuation { cont in
      provider.loadObject(ofClass: UIImage.self) { obj, error in
        if let error { cont.resume(throwing: error); return }
        cont.resume(returning: obj as? UIImage)
      }
    }
  }
}

enum ShareError: LocalizedError {
  case noImage
  var errorDescription: String? { "No image in share payload" }
}

struct ShareLoadingView: View {
  var onCancel: () -> Void
  var body: some View {
    VStack(spacing: 16) {
      ProgressView("Loading…")
      Button("Cancel", action: onCancel)
    }
    .padding()
  }
}

struct ShareErrorView: View {
  let message: String
  var onClose: () -> Void
  var body: some View {
    VStack(spacing: 12) {
      Text(message).multilineTextAlignment(.center)
      Button("Close", action: onClose)
    }
    .padding()
  }
}
