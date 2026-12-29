import Foundation

enum AppConstants {
  static let appGroupId = "group.com.alpha.arkadmin"
  static let defaultLocalBase = "http://192.168.0.109:8090"
  static let defaultRemoteBase = "http://ans4u.myds.me:8090"
  static let defaultMacLocalBase = "http://127.0.0.1:8080"
  static let pendingStudentKey = "pending_train_student_id"
  static let pendingStudentNameKey = "pending_train_student_name"
  static let dismissedStudentsKey = "dismissed_train_student_ids"
  static let dismissedStudentNamesKey = "dismissed_train_student_names"
  static let lastLearnStudentKey = "last_learn_student_id"
  static let lastLearnLabelKey = "last_learn_progress_label"
  static let lastLearnEnoughKey = "last_learn_enough"
  static let lastLearnSamplesKey = "last_learn_sample_count"
  static let lastLearnAtKey = "last_learn_at"
  static let coPayStudentIdsKey = "copay_student_ids"
  static let coPayStudentNamesKey = "copay_student_names"
  static let pendingMatchFlagKey = "pending_match_ready"
  static let pendingMatchOcrKey = "pending_match_ocr"
  static let pendingMatchPayeeKey = "pending_match_payee"
  static let pendingMatchAmountKey = "pending_match_amount"
  static let pendingMatchDateKey = "pending_match_date"
  static let pendingMatchBankKey = "pending_match_bank"
  static let pendingMatchImageName = "pending_match.jpg"
  static let tokenKey = "auth_token"
  static let usernameKey = "username"
  static let baseURLKey = "api_base_url"
  static let useRemoteKey = "use_remote"
}

extension Notification.Name {
  /// Posted when API returns JWT/401 expired — SessionStore should clear login.
  static let arkAdminSessionExpired = Notification.Name("arkAdminSessionExpired")
}
