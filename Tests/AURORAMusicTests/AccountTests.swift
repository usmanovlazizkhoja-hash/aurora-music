import XCTest
@testable import AURORAMusic

@MainActor
final class AccountTests: XCTestCase {
    private let http = FakeHTTPClient()
    private let web = FakeWebSignIn()
    private let keys = FakeKeyStore()
    private let defaults = UserDefaults(suiteName: "account-\(UUID().uuidString)") ?? .standard
    private let session = #"{"localId":"u1","email":"me@example.org","idToken":"id1","refreshToken":"r1","expiresIn":"3600"}"#

    private func makeAccount() -> AuroraAccount {
        AuroraAccount(
            service: FirebaseAuth(key: "KEY", http: http), google: GoogleClient(id: "123-abc.apps.googleusercontent.com"),
            http: http, web: web, keys: keys, defaults: defaults
        )
    }

    private func sent(_ index: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: http.posted[index]) as? [String: Any])
    }

    func testWithoutAKeyThereIsNoAccount() {
        XCTAssertNil(FirebaseAuth(key: "", http: http))
        XCTAssertNil(FirebaseAuth(key: nil, http: http))
        let account = AuroraAccount(service: nil, google: nil, http: http, web: web, keys: FakeKeyStore(key: "old"), defaults: defaults)
        XCTAssertFalse(account.isAvailable)
        XCTAssertFalse(account.isSignedIn)
    }

    func testANewAccountIsKeptAfterARestartUntilSigningOut() async throws {
        http.answer("accounts:signUp?key=KEY", session)
        let account = makeAccount()
        await account.createAccount(email: " me@example.org\n", password: "12345678")
        XCTAssertNil(account.problem)
        XCTAssertTrue(account.isSignedIn)
        XCTAssertEqual(account.email, "me@example.org")
        XCTAssertEqual(keys.key, "r1")
        XCTAssertEqual(try sent(0)["email"] as? String, "me@example.org")
        XCTAssertEqual(try sent(0)["returnSecureToken"] as? Bool, true)

        let later = makeAccount()
        XCTAssertTrue(later.isSignedIn)
        XCTAssertEqual(later.email, "me@example.org")
        later.signOut()
        XCTAssertFalse(later.isSignedIn)
        XCTAssertNil(keys.key)
        XCTAssertEqual(makeAccount().email, "")
    }

    func testMistakesAreExplainedAndDoNotSignIn() async {
        let account = makeAccount()
        await account.createAccount(email: "me@example.org", password: "1234567")
        XCTAssertEqual(account.problem, AccountError.weakPassword.localizedDescription)
        XCTAssertTrue(http.requests.isEmpty)

        http.answer("signUp", #"{"error":{"code":400,"message":"EMAIL_EXISTS"}}"#)
        await account.createAccount(email: "me@example.org", password: "12345678")
        XCTAssertEqual(account.problem, AccountError.emailTaken.localizedDescription)

        http.answer("signInWithPassword", #"{"error":{"code":400,"message":"INVALID_LOGIN_CREDENTIALS"}}"#)
        await account.signIn(email: "me@example.org", password: "x")
        XCTAssertEqual(account.problem, AccountError.wrongLogin.localizedDescription)
        XCTAssertFalse(account.isSignedIn)
        XCTAssertFalse(account.isBusy)
    }

    func testGoogleProvesWhoTheUserIs() async throws {
        // The example of RFC 7636.
        XCTAssertEqual(
            GoogleAuthorization.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        )
        let account = makeAccount()
        await account.signInWithGoogle()
        XCTAssertFalse(account.isSignedIn)
        XCTAssertNil(account.problem, "Closing the page is not an error")

        web.answer = { page, scheme in
            let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertEqual(items.first { $0.name == "scope" }?.value, "openid email")
            let state = items.first { $0.name == "state" }?.value ?? ""
            return try XCTUnwrap(URL(string: "\(scheme):/oauth2redirect?state=\(state)&code=4/abc"))
        }
        http.answer("oauth2.googleapis.com/token", #"{"access_token":"a","id_token":"google.id.token"}"#)
        http.answer("signInWithIdp", session)
        await account.signInWithGoogle()
        XCTAssertNil(account.problem)
        XCTAssertTrue(account.isSignedIn)
        XCTAssertTrue(String(decoding: http.posted[0], as: UTF8.self).contains("code=4%2Fabc&code_verifier="))
        XCTAssertEqual(try sent(1)["postBody"] as? String, "id_token=google.id.token&providerId=google.com")

        // An answer that belongs to another attempt is refused.
        web.answer = { _, scheme in try XCTUnwrap(URL(string: "\(scheme):/oauth2redirect?state=other&code=1")) }
        await account.signInWithGoogle()
        XCTAssertNotNil(account.problem)
    }

    func testTheSessionIsRenewedAndAnEndedOneSignsOut() async throws {
        try keys.save("old")
        http.answer("securetoken.googleapis.com", #"{"user_id":"u1","id_token":"id2","refresh_token":"r2","expires_in":"3600"}"#)
        let account = makeAccount()
        let first = try await account.currentSession()
        let second = try await account.currentSession()
        XCTAssertEqual(first.token, "id2")
        XCTAssertEqual(second, first)
        XCTAssertEqual(http.requests.count, 1)
        XCTAssertEqual(keys.key, "r2")

        let ended = FakeHTTPClient()
        ended.answer("securetoken", #"{"error":{"code":400,"message":"TOKEN_EXPIRED"}}"#)
        let other = AuroraAccount(service: FirebaseAuth(key: "KEY", http: ended), google: nil, http: ended, web: web, keys: keys, defaults: defaults)
        do { _ = try await other.currentSession(); XCTFail("An ended session must not be used") } catch {
            XCTAssertEqual(error as? AccountError, .signInAgain)
        }
        XCTAssertFalse(other.isSignedIn)
    }

    func testDeletingTheAccountAndForgettingThePassword() async throws {
        http.answer("signInWithPassword", session)
        http.answer("accounts:delete", "{}")
        http.answer("sendOobCode", #"{"error":{"code":400,"message":"EMAIL_NOT_FOUND"}}"#)
        let account = makeAccount()
        // Whether an address has an account is nobody else's business.
        let wasSent = await account.sendPasswordReset(to: "you@example.org")
        XCTAssertTrue(wasSent)
        await account.signIn(email: "me@example.org", password: "12345678")
        await account.deleteAccount()
        XCTAssertNil(account.problem)
        XCTAssertFalse(account.isSignedIn)
        XCTAssertNil(keys.key)
        XCTAssertEqual(try sent(2)["idToken"] as? String, "id1")
    }
}
