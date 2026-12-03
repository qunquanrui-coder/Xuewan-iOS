struct LocalEndpoint: Equatable {
    let host: String
    let port: UInt16

    init?(address: String, port: String) {
        let addressParts = address.split(separator: ".", omittingEmptySubsequences: false)
        let octets = addressParts.compactMap { part -> UInt8? in
            guard (1...3).contains(part.count), part.utf8.allSatisfy({ (48...57).contains($0) }) else {
                return nil
            }
            return UInt8(part)
        }
        guard addressParts.count == 4, octets.count == 4,
              (1...5).contains(port.utf8.count), port.utf8.allSatisfy({ (48...57).contains($0) }),
              let port = UInt16(port), port != 0 else {
            return nil
        }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (172, 16...31), (192, 168): break
        default: return nil
        }
        self.host = octets.map(String.init).joined(separator: ".")
        self.port = port
    }
}
