import Foundation

/// App Group settings shared by main app + Share Extension.
/// Falls back to standard UserDefaults when the App Group suite is unavailable
/// (common before signing/capabilities are fully provisioned).
enum SharedSettings {
  private static var defaults: UserDefaults {
    if let suite = UserDefaults(suiteName: AppConstants.appGroupId) {
      return suite
    }
    return .standard
  }

  static var baseURL: String {
    get {
      if let custom = defaults.string(forKey: AppConstants.baseURLKey), !custom.isEmpty {
        return custom
      }
      return useRemote ? AppConstants.defaultRemoteBase : AppConstants.defaultLocalBase
    }
    set {
      defaults.set(newValue, forKey: AppConstants.baseURLKey)
    }
  }

  static var useRemote: Bool {
    // Default Remote: LAN NAS is often unreachable off home Wi‑Fi.
    get {
      guard defaults.object(forKey: AppConstants.useRemoteKey) != nil else { return true }
      return defaults.bool(forKey: AppConstants.useRemoteKey)
    }
    set { defaults.set(newValue, forKey: AppConstants.useRemoteKey) }
  }

  static var token: String {
    get { defaults.string(forKey: AppConstants.tokenKey) ?? "" }
    set { defaults.set(newValue, forKey: AppConstants.tokenKey) }
  }

  static var username: String {
    get { defaults.string(forKey: AppConstants.usernameKey) ?? "" }
    set { defaults.set(newValue, forKey: AppConstants.usernameKey) }
  }

  static var pendingTrainStudentId: Int? {
    get {
      let v = defaults.integer(forKey: AppConstants.pendingStudentKey)
      return v > 0 ? v : nil
    }
    set {
      if let newValue {
        defaults.set(newValue, forKey: AppConstants.pendingStudentKey)
      } else {
        defaults.removeObject(forKey: AppConstants.pendingStudentKey)
      }
    }
  }

  static var pendingTrainStudentName: String {
    get { defaults.string(forKey: AppConstants.pendingStudentNameKey) ?? "" }
    set { defaults.set(newValue, forKey: AppConstants.pendingStudentNameKey) }
  }

  /// Students hidden from the Train suggestion list (local only).
  static var dismissedTrainStudentIds: Set<Int> {
    get {
      let arr = defaults.array(forKey: AppConstants.dismissedStudentsKey) as? [Int] ?? []
      return Set(arr)
    }
    set {
      defaults.set(Array(newValue).sorted(), forKey: AppConstants.dismissedStudentsKey)
    }
  }

  static var dismissedTrainStudentNames: [Int: String] {
    get {
      let raw = defaults.dictionary(forKey: AppConstants.dismissedStudentNamesKey) as? [String: String] ?? [:]
      var out: [Int: String] = [:]
      for (k, v) in raw {
        if let id = Int(k) { out[id] = v }
      }
      return out
    }
    set {
      var raw: [String: String] = [:]
      for (id, name) in newValue { raw[String(id)] = name }
      defaults.set(raw, forKey: AppConstants.dismissedStudentNamesKey)
    }
  }

  static func dismissTrainStudent(_ id: Int, name: String = "") {
    var set = dismissedTrainStudentIds
    set.insert(id)
    dismissedTrainStudentIds = set
    if !name.isEmpty {
      var names = dismissedTrainStudentNames
      names[id] = name
      dismissedTrainStudentNames = names
    }
    if pendingTrainStudentId == id {
      pendingTrainStudentId = nil
      pendingTrainStudentName = ""
    }
  }

  static func undismissTrainStudent(_ id: Int) {
    var set = dismissedTrainStudentIds
    set.remove(id)
    dismissedTrainStudentIds = set
    var names = dismissedTrainStudentNames
    names.removeValue(forKey: id)
    dismissedTrainStudentNames = names
  }

  static func clearDismissedTrainStudents() {
    dismissedTrainStudentIds = []
    dismissedTrainStudentNames = [:]
  }

  /// Written by Share Extension after learn; main app reads on Refresh / appear.
  static func saveLastLearn(studentId: Int, label: String, enough: Bool, sampleCount: Int) {
    defaults.set(studentId, forKey: AppConstants.lastLearnStudentKey)
    defaults.set(label, forKey: AppConstants.lastLearnLabelKey)
    defaults.set(enough, forKey: AppConstants.lastLearnEnoughKey)
    defaults.set(sampleCount, forKey: AppConstants.lastLearnSamplesKey)
    defaults.set(Date().timeIntervalSince1970, forKey: AppConstants.lastLearnAtKey)
    defaults.synchronize()
  }

  static var lastLearnStudentId: Int? {
    let v = defaults.integer(forKey: AppConstants.lastLearnStudentKey)
    return v > 0 ? v : nil
  }

  static var lastLearnProgressLabel: String {
    defaults.string(forKey: AppConstants.lastLearnLabelKey) ?? ""
  }

  static var lastLearnEnough: Bool {
    defaults.bool(forKey: AppConstants.lastLearnEnoughKey)
  }

  static var lastLearnSampleCount: Int {
    defaults.integer(forKey: AppConstants.lastLearnSamplesKey)
  }

  /// Extra students who share the same parent payer (taught together).
  static var coPayStudentIds: [Int] {
    get { (defaults.array(forKey: AppConstants.coPayStudentIdsKey) as? [Int]) ?? [] }
    set { defaults.set(newValue, forKey: AppConstants.coPayStudentIdsKey); defaults.synchronize() }
  }

  static var coPayStudentNames: [Int: String] {
    get {
      let raw = defaults.dictionary(forKey: AppConstants.coPayStudentNamesKey) as? [String: String] ?? [:]
      var out: [Int: String] = [:]
      for (k, v) in raw { if let id = Int(k) { out[id] = v } }
      return out
    }
    set {
      var raw: [String: String] = [:]
      for (id, name) in newValue { raw[String(id)] = name }
      defaults.set(raw, forKey: AppConstants.coPayStudentNamesKey)
      defaults.synchronize()
    }
  }

  static func addCoPayStudent(id: Int, name: String) {
    var ids = coPayStudentIds
    if !ids.contains(id) { ids.append(id) }
    coPayStudentIds = ids
    var names = coPayStudentNames
    names[id] = name
    coPayStudentNames = names
  }

  static func removeCoPayStudent(_ id: Int) {
    coPayStudentIds = coPayStudentIds.filter { $0 != id }
    var names = coPayStudentNames
    names.removeValue(forKey: id)
    coPayStudentNames = names
  }

  static func clearCoPayStudents() {
    coPayStudentIds = []
    coPayStudentNames = [:]
  }

  // MARK: - Pending Match (WhatsApp → Match tab)

  private static var containerURL: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupId)
  }

  static var pendingMatchImageURL: URL? {
    containerURL?.appendingPathComponent(AppConstants.pendingMatchImageName)
  }

  static var hasPendingMatch: Bool {
    defaults.bool(forKey: AppConstants.pendingMatchFlagKey)
  }

  static func savePendingMatch(
    imageJPEG: Data,
    ocrText: String,
    payee: String?,
    amount: Double?,
    payDate: String?,
    bank: Int
  ) {
    if let url = pendingMatchImageURL {
      try? imageJPEG.write(to: url, options: .atomic)
    }
    defaults.set(true, forKey: AppConstants.pendingMatchFlagKey)
    defaults.set(ocrText, forKey: AppConstants.pendingMatchOcrKey)
    defaults.set(payee, forKey: AppConstants.pendingMatchPayeeKey)
    if let amount {
      defaults.set(amount, forKey: AppConstants.pendingMatchAmountKey)
    } else {
      defaults.removeObject(forKey: AppConstants.pendingMatchAmountKey)
    }
    defaults.set(payDate, forKey: AppConstants.pendingMatchDateKey)
    defaults.set(bank, forKey: AppConstants.pendingMatchBankKey)
    defaults.synchronize()
  }

  static func consumePendingMatch() -> (
    imageData: Data?,
    ocrText: String,
    payee: String?,
    amount: Double?,
    payDate: String?,
    bank: Int
  )? {
    guard hasPendingMatch else { return nil }
    defaults.set(false, forKey: AppConstants.pendingMatchFlagKey)
    let ocr = defaults.string(forKey: AppConstants.pendingMatchOcrKey) ?? ""
    let payee = defaults.string(forKey: AppConstants.pendingMatchPayeeKey)
    let amount: Double? = defaults.object(forKey: AppConstants.pendingMatchAmountKey) != nil
      ? defaults.double(forKey: AppConstants.pendingMatchAmountKey)
      : nil
    let payDate = defaults.string(forKey: AppConstants.pendingMatchDateKey)
    let bank = defaults.object(forKey: AppConstants.pendingMatchBankKey) != nil
      ? defaults.integer(forKey: AppConstants.pendingMatchBankKey)
      : 1
    var imageData: Data?
    if let url = pendingMatchImageURL {
      imageData = try? Data(contentsOf: url)
      try? FileManager.default.removeItem(at: url)
    }
    defaults.synchronize()
    return (imageData, ocr, payee, amount, payDate, bank)
  }

  /// Flush App Group so Share Extension sees the selected student + token immediately.
  static func flush() {
    defaults.synchronize()
  }
}
