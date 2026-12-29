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
    for item in items {
      guard let attachments = item.attachments else { continue }
      for provider in attachments {
        // WhatsApp photo shares often include a text attachment beside the image.
        guard isImageAttachment(provider) else { continue }
        if let img = try? await loadImage(from: provider) {
          images.append(img)
        }
        if images.count >= 10 { break }
      }
      if images.count >= 10 { break }
    }
    return images
  }

  private func isImageAttachment(_ provider: NSItemProvider) -> Bool {
    let imageTypes: [UTType] = [.image, .jpeg, .png, .heic, .heif]
    if imageTypes.contains(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
      return true
    }
    if provider.registeredTypeIdentifiers.contains(where: { UTType($0)?.conforms(to: .image) == true }) {
      return true
    }
    return provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
  }

  /// WhatsApp / Photos often return UIImage, a file URL, or Data from `loadItem`.
  private func loadImage(from provider: NSItemProvider) async throws -> UIImage? {
    if let typeID = preferredImageTypeIdentifier(from: provider),
       let image = try? await loadImageViaItem(provider, typeIdentifier: typeID) {
      return image
    }

    if provider.canLoadObject(ofClass: UIImage.self) {
      if let image = try await withCheckedThrowingContinuation({ (cont: CheckedContinuation<UIImage?, Error>) in
        _ = provider.loadObject(ofClass: UIImage.self) { obj, error in
          if let error { cont.resume(throwing: error); return }
          cont.resume(returning: obj as? UIImage)
        }
      }) {
        return image
      }
    }

    if let typeID = preferredImageTypeIdentifier(from: provider),
       let data = try? await loadData(from: provider, typeIdentifier: typeID),
       let image = UIImage(data: data) {
      return image
    }

    return try await loadImageFromFileURL(provider)
  }

  private func preferredImageTypeIdentifier(from provider: NSItemProvider) -> String? {
    for id in provider.registeredTypeIdentifiers {
      if UTType(id)?.conforms(to: .image) == true {
        return id
      }
    }
    let imageTypes: [UTType] = [.jpeg, .png, .heic, .heif, .image]
    return imageTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) })?.identifier
  }

  private func loadImageViaItem(_ provider: NSItemProvider, typeIdentifier: String) async throws -> UIImage? {
    guard provider.hasItemConformingToTypeIdentifier(typeIdentifier) else { return nil }
    let item: NSSecureCoding? = try await withCheckedThrowingContinuation { cont in
      provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
        if let error { cont.resume(throwing: error); return }
        cont.resume(returning: item)
      }
    }
    return image(fromLoadedItem: item)
  }

  private func loadData(from provider: NSItemProvider, typeIdentifier: String) async throws -> Data? {
    try await withCheckedThrowingContinuation { cont in
      provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, error in
        if let error { cont.resume(throwing: error); return }
        cont.resume(returning: data)
      }
    }
  }

  private func loadImageFromFileURL(_ provider: NSItemProvider) async throws -> UIImage? {
    let fileURLType = UTType.fileURL.identifier
    guard provider.hasItemConformingToTypeIdentifier(fileURLType) else { return nil }
    let item: NSSecureCoding? = try await withCheckedThrowingContinuation { cont in
      provider.loadItem(forTypeIdentifier: fileURLType, options: nil) { item, error in
        if let error { cont.resume(throwing: error); return }
        cont.resume(returning: item)
      }
    }
    return image(fromLoadedItem: item)
  }

  private func image(fromLoadedItem item: NSSecureCoding?) -> UIImage? {
    if let image = item as? UIImage {
      return image
    }
    if let data = item as? Data {
      if let image = UIImage(data: data) { return image }
      if let url = URL(dataRepresentation: data, relativeTo: nil) {
        return image(fromFileURL: url)
      }
    }
    if let url = item as? URL {
      return image(fromFileURL: url)
    }
    return nil
  }

  private func image(fromFileURL url: URL) -> UIImage? {
    let accessed = url.startAccessingSecurityScopedResource()
    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
    if let image = UIImage(contentsOfFile: url.path) {
      return image
    }
    guard let data = try? Data(contentsOf: url) else { return nil }
    return UIImage(data: data)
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
