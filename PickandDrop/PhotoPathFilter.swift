//
//  PhotoPathFilter.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 12/29/26.
//

import Foundation

func archiveFilter<Value: CustomStringConvertible>(
    _ column: String, _ value: Value?
) throws -> String {
    guard let path = value?.description else {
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
