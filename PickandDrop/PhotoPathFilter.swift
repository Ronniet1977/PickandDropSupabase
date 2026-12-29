//
//  PhotoPathFilter.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 12/29/26.
//

import Foundation

func photoPathFilter(
    column: String,
    path: String?
) throws -> String {

    guard let path else {
        return "&\(column)=is.null"
    }

    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-_.")

    guard let encodedPath =
        path.addingPercentEncoding(
            withAllowedCharacters: allowed
        )
    else {
        throw URLError(.badURL)
    }

    return "&\(column)=eq.\(encodedPath)"
}
