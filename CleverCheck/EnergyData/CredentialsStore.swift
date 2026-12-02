//
//  CredentialsStore.swift
//  CleverCheck
//
//  Created by Ulrich Ruth on 02/12/2026.
//

import Foundation
import Security

enum CredentialsStore {
    private static let service = "info.rueth.CleverCheck"
    
    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let returnValue = String(data: data, encoding: .utf8),
              !returnValue.isEmpty else {
            return nil
        }

        return returnValue
    }

    static func save(_ value: String, account: String) throws {
        let normalizedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = normalizedValue.data(using: .utf8), !normalizedValue.isEmpty else {
            throw DataError(message: NSLocalizedString("Value cannot be empty.", comment: ""))
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw DataError(message: "Failed to store value. Status code: \(addStatus)")
            }
        } else if updateStatus != errSecSuccess {
            throw DataError(message: "Failed to update value. Status code: \(updateStatus)")
        }
    }

    static func clear(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DataError(message: "Failed to remove data. Status code: \(status)")
        }
    }
}
