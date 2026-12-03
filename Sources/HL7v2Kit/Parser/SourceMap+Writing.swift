// SourceMap+Writing.swift
// #80: the inverse of `SourceMap.text`, a message's text written in its declared character sets and switching scheme,
// with the bytes of what is unchanged kept as read.

import Foundation

extension SourceMap {
    /// Why ``SourceMap/bytes(for:)`` did not write a text.
    public enum WriteError: Error, Equatable, Sendable {
        /// The character at this UTF-16 offset of the text (as `NSString` and `NSRange` count) is in none of the
        /// character sets the message declares.
        case characterNotWritable(utf16Offset: Int)
        /// The text's MSH-18 names a character set HL7v2Kit does not support.
        case unsupportedCharacterEncoding(declared: String)
    }

    /// The bytes of `text` in the input's character sets and switching scheme: the inverse of ``text``.
    ///
    /// Pass ``text`` as edited, which need not parse. The text the edit left unchanged at its start and at its end
    /// keeps the input's bytes, a byte-order mark included, and what lies between is written in the character sets
    /// MSH-18 declares, by the switching scheme the message uses (ISO 2022's escapes, or HL7's under MSH-20 `2.3` and
    /// on v2.3), so unchanged text gives the input bytes. In a message that switches, the changed span widens to where
    /// the input is back in its default set, and that span is written as ``Message/serialize()`` writes a switched
    /// value: a typed kanji inside a run joins it, one between characters each switched on their own comes with its
    /// own switch, and a deleted character takes only its bytes and any switch it alone needed.
    ///
    /// One span per call: the bytes between the first change and the last are written anew. That is the input's
    /// bytes again in the one-byte, multi-byte and Unicode sets and in the package's own ISO 2022 form, whatever the
    /// edits. Written in another valid form (each character switched on its own), a run between two changes made in
    /// one call is written in the package's form; call once per edit to keep it.
    ///
    /// Where MSH-1, MSH-2, MSH-18 or MSH-20 now read otherwise than in ``text``, the whole text is written in the sets
    /// it now declares, with no bytes kept, as ``Message/set(_:at:)`` re-encodes a message on an MSH-18 edit.
    ///
    /// - Throws: ``WriteError/characterNotWritable(utf16Offset:)`` for the first character no declared set writes;
    ///   ``WriteError/unsupportedCharacterEncoding(declared:)`` when the text's MSH-18 names a set HL7v2Kit does not
    ///   support.
    public func bytes(for text: String) throws(WriteError) -> Data {
        guard let origin, CharacterEncoding.writingDeclaration(in: text) == CharacterEncoding.writingDeclaration(in: self.text) else {
            return try Self.writtenAfresh(text, readHL7Escapes: origin?.hl7Escape != nil)
        }
        let data = origin.data
        if text == self.text { return data }

        // The common start and end, by Unicode scalar; the end does not reach back into the start.
        let old = self.text.unicodeScalars, new = text.unicodeScalars
        var oldStart = old.startIndex, newStart = new.startIndex, cutStart = 0
        while oldStart < old.endIndex, newStart < new.endIndex, old[oldStart] == new[newStart] {
            old.formIndex(after: &oldStart)
            new.formIndex(after: &newStart)
            cutStart += 1
        }
        var oldEnd = old.endIndex, newEnd = new.endIndex, kept = 0
        while oldEnd > oldStart, newEnd > newStart {
            let o = old.index(before: oldEnd), n = new.index(before: newEnd)
            guard old[o] == new[n] else { break }
            oldEnd = o
            newEnd = n
            kept += 1
        }
        let count = old.count
        var cutEnd = count - kept

        // In a switched message, cut only where the input is in its default set (a switch away counts on the
        // character after it, a return on the one before), so the written span starts and ends there too.
        let encoding = origin.characterEncoding, alternates = origin.alternateCharacterSets
        if Serializer.switches(encoding, alternates: alternates) {
            let payload = Data(data[(data.startIndex + textBytes.lowerBound)...])
            let states = ISO2022.read(payload, defaultSet: ISO2022.base(of: encoding),
                                      delimiters: ISO2022.headerDelimiters(payload),
                                      hl7Escape: origin.hl7Escape?.asciiValue, recordsStates: true).defaultBefore
            if states.count == count {
                while cutStart > 0, !states[cutStart] {
                    cutStart -= 1
                    old.formIndex(before: &oldStart)
                    new.formIndex(before: &newStart)
                }
                while cutEnd < count, !states[cutEnd] {
                    cutEnd += 1
                    old.formIndex(after: &oldEnd)
                    new.formIndex(after: &newEnd)
                }
            } else {
                // The read does not follow the text character by character: write it all.
                (cutStart, oldStart, newStart) = (0, old.startIndex, new.startIndex)
                (cutEnd, oldEnd, newEnd) = (count, old.endIndex, new.endIndex)
            }
        }

        // The input byte where the scalar at `index` (`count`: the end) begins.
        func byte(_ index: Int, _ at: String.Index) -> Int {
            if let starts = scalarByteStarts { return textBytes.lowerBound + starts[index] }
            if encoding == .utf8 { return textBytes.lowerBound + self.text.utf8.distance(from: self.text.utf8.startIndex, to: at) }
            return textBytes.lowerBound + index
        }
        let middle = try Self.encode(Substring(new[newStart..<newEnd]), in: encoding, alternates: alternates,
                                     hl7Escape: origin.hl7Escape,
                                     utf16Base: text.utf16.distance(from: text.utf16.startIndex, to: newStart))
        var out = Data(data[data.startIndex..<(data.startIndex + byte(cutStart, oldStart))])
        out.append(middle)
        out.append(data[(data.startIndex + byte(cutEnd, oldEnd))...])
        return out
    }

    // `text` in the sets its own MSH-18 and MSH-20 declare, as a message read from it would be written. Where MSH-20
    // names no scheme, `readHL7Escapes` (the map's message switched by HL7's escapes, as on v2.3) carries on.
    private static func writtenAfresh(_ text: String, readHL7Escapes: Bool) throws(WriteError) -> Data {
        let encoding: CharacterEncoding
        do throws(ParseError) {
            encoding = try CharacterEncoding.detect(in: text)
        } catch {
            throw .unsupportedCharacterEncoding(declared: CharacterEncoding.declaredName(in: text) ?? "")
        }
        let alternates = CharacterEncoding.alternateNames(in: text).compactMap(CharacterEncoding.from(mshField18:))
        let scheme = CharacterEncoding.msh20(in: text).flatMap(CharacterSetSwitching.init(mshField20:))
        let msh2 = CharacterEncoding.writingDeclaration(in: text)[1]
        let hl7 = scheme == .hl7Escapes || scheme == nil && readHL7Escapes ? msh2?.dropFirst(2).first : nil
        return try encode(Substring(text), in: encoding, alternates: alternates, hl7Escape: hl7, utf16Base: 0)
    }

    // `text` in these sets, or the error naming its first character none of them writes, at `utf16Base` plus its
    // UTF-16 offset in `text`.
    private static func encode(_ text: Substring, in encoding: CharacterEncoding, alternates: [CharacterEncoding],
                               hl7Escape: Character?, utf16Base: Int) throws(WriteError) -> Data {
        if let bytes = Serializer.encoded(String(text), in: encoding, alternates: alternates, hl7Escape: hl7Escape,
                                          lenient: false) {
            return bytes
        }
        var offset = utf16Base
        for character in text {
            if Serializer.encoded(String(character), in: encoding, alternates: alternates, hl7Escape: hl7Escape,
                                  lenient: false) == nil {
                throw .characterNotWritable(utf16Offset: offset)
            }
            offset += character.utf16.count
        }
        throw .characterNotWritable(utf16Offset: utf16Base)
    }
}
