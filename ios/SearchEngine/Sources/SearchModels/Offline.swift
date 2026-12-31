import Foundation

extension Error {
    /// The phone itself has no connection, as opposed to the other end being away.
    public var meansOffline: Bool {
        guard let code = (self as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(code)
    }
}
