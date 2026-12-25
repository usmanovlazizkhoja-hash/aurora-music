import Foundation

enum AccountError: LocalizedError, Equatable {
    case emailTaken, wrongLogin, weakPassword, badEmail, tooManyAttempts, signInAgain, unavailable
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .emailTaken: String(localized: "There is already an account with this email. Sign in instead.")
        case .wrongLogin: String(localized: "The email or the password is wrong.")
        case .weakPassword: String(localized: "Choose a password of at least 8 characters.")
        case .badEmail: String(localized: "This does not look like an email address.")
        case .tooManyAttempts: String(localized: "Too many attempts. Wait a few minutes and try again.")
        case .signInAgain: String(localized: "For your safety, sign in again and repeat this.")
        case .unavailable: String(localized: "The account service is not responding. Try again later.")
        case let .refused(reason): String(localized: "The account service says: \(reason)")
        }
    }
}
