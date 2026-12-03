// SourceMap+Writing.swift
// #80: the inverse of `SourceMap.text`, a message's text written in its declared character sets and switching scheme,
// with the bytes of what is unchanged kept as read.

import Foundation

extension SourceMap {
    /// Why ``SourceMap/bytes(for:)`` did not write a text.
    public enum WriteError: Error, Equatable, Sendable {
        /// The character at this UTF-16 offset of the text (as `NSString` and `NSRange` count) cannot be written so
        /// that it reads back as itself: it is in none of the character sets the message declares, or it begins what
        /// the message's scheme reads as a switch (an ESC typed as text, or HL7's `\Mxxyyzz\` under that scheme).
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
    /// One span per call: the bytes between the first change and the last are written anew, each character in its
    /// set's own form. That is the input's bytes again wherever the input spelt each character that way. A character
    /// spelt another way between two changes made in one call (GB 18030's single byte `0x80` for the euro sign, or a
    /// run whose characters are each switched on their own) is written in the set's form; call once per edit to keep
    /// it.
    ///
    /// Where MSH-1, MSH-2, MSH-18 or MSH-20 now read otherwise than in ``text``, or MSH-12 moves onto or off v2.3
    /// (which, with no MSH-20, switches by HL7's escapes), the whole text is written in the sets it now declares, as
    /// ``Message/set(_:at:)`` re-encodes a message on an MSH-18 edit: no bytes are kept but a byte-order mark in the
    /// input's set, and a UTF-16 or UTF-32 message whose MSH-18 still names its form keeps its byte order.
    ///
    /// - Throws: ``WriteError/characterNotWritable(utf16Offset:)`` for the first character that cannot be written to
    ///   read back as itself;
    ///   ``WriteError/unsupportedCharacterEncoding(declared:)`` when the text's MSH-18 names a set HL7v2Kit does not
    ///   support.
    public func bytes(for text: String) throws(WriteError) -> Data {
        guard let origin, CharacterEncoding.writingDeclaration(in: text) == CharacterEncoding.writingDeclaration(in: self.text) else {
            return try writtenAfresh(text)
        }
        let data = origin.data
        // By scalar: a canonically equivalent text is another text, which may not be writable.
        if text.unicodeScalars.elementsEqual(self.text.unicodeScalars) { return data }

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
                                      delimiters: ISO2022.headerDelimiters(payload), hl7Escape: origin.hl7Escape?.asciiValue, recordsStates: true).defaultBefore
            // One entry per scalar and one for the end, where text typed after the last character goes.
            if states.count == count + 1 {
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
        let start = text.utf16.distance(from: text.utf16.startIndex, to: newStart)
        let middle = try Self.encode(Substring(new[newStart..<newEnd]), in: encoding, alternates: alternates,
                                     hl7Escape: origin.hl7Escape, utf16Base: start)
        var out = Data(data[data.startIndex..<(data.startIndex + byte(cutStart, oldStart))])
        out.append(middle)
        out.append(data[(data.startIndex + byte(cutEnd, oldEnd))...])
        try Self.readBack(out, as: text, editAt: start)
        return out
    }

    // `text` in the sets its own MSH-18 and MSH-20 declare, as a message read from it would be written: by HL7's
    // escapes under MSH-20 `2.3`, or with no MSH-20 on v2.3 where the input was switched by them. A UTF-16 or UTF-32
    // input whose form MSH-18 still names keeps its byte order, as `Message.set(_:at:)` keeps it (#70), and text in
    // the input's set keeps its byte-order mark.
    private func writtenAfresh(_ text: String) throws(WriteError) -> Data {
        var encoding: CharacterEncoding
        do throws(ParseError) {
            encoding = try CharacterEncoding.detect(in: text)
        } catch {
            throw .unsupportedCharacterEncoding(declared: CharacterEncoding.declaredName(in: text) ?? "")
        }
        if let input = origin?.characterEncoding, input.isWide, input.isNamed(by: CharacterEncoding.declaredName(in: text) ?? "") {
            encoding = input
        }
        let alternates = CharacterEncoding.alternateNames(in: text).compactMap(CharacterEncoding.from(mshField18:))
        let scheme = CharacterEncoding.msh20(in: text).flatMap(CharacterSetSwitching.init(mshField20:))
        let msh2 = CharacterEncoding.writingDeclaration(in: text)[1]
        let readHL7Escapes = origin?.hl7Escape != nil && CharacterEncoding.declaresVersion23(in: text)
        let hl7 = scheme == .hl7Escapes || scheme == nil && readHL7Escapes ? msh2?.dropFirst(2).first : nil
        var out = origin.flatMap { encoding == $0.characterEncoding ? $0.data.prefix(textBytes.lowerBound) : nil } ?? Data()
        out.append(try Self.encode(Substring(text), in: encoding, alternates: alternates, hl7Escape: hl7, utf16Base: 0))
        try Self.readBack(out, as: text, editAt: 0)
        return out
    }

    // Whether `bytes` give `text` back, read as a map of them reads them. An ESC or HL7's switching escape typed as
    // text, alone or with the bytes kept beside it, reads as a switch, by the parser's rule for HL7's escapes (any
    // v2.3, whatever MSH-20 says), and a character a set writes as another reads as that one (#80: the inverse of
    // `text`). The error names the first character that does not come back, or, where the bytes do not decode at all,
    // a NUL in the text, else the start of the edit (`editAt`).
    private static func readBack(_ bytes: Data, as text: String, editAt: Int) throws(WriteError) {
        let scalars = text.unicodeScalars
        guard !scalars.isEmpty else { return }  // no character to refuse, and the parser reads no empty input
        guard let read = try? Parser.decodeWirePayload(bytes).decoded else {
            throw .characterNotWritable(utf16Offset: text.utf16.firstIndex(of: 0).map { $0.utf16Offset(in: text) } ?? editAt)
        }
        if read.unicodeScalars.elementsEqual(scalars) { return }
        let same = zip(scalars, read.unicodeScalars).prefix { $0 == $1 }.count
        let first = scalars.index(scalars.startIndex, offsetBy: min(same, max(scalars.count - 1, 0)))
        throw .characterNotWritable(utf16Offset: text.utf16.distance(from: text.startIndex, to: first))
    }

    // `text` in these sets, or the error naming the first character none of them writes, at `utf16Base` plus its
    // UTF-16 offset in `text`.
    private static func encode(_ text: Substring, in encoding: CharacterEncoding, alternates: [CharacterEncoding],
                               hl7Escape: Character?, utf16Base: Int) throws(WriteError) -> Data {
        func offset(_ index: String.Index) -> Int { utf16Base + text.utf16.distance(from: text.startIndex, to: index) }
        guard let bytes = Serializer.encoded(String(text), in: encoding, alternates: alternates, hl7Escape: hl7Escape,
                                             lenient: false) else {
            for index in text.indices where Serializer.encoded(String(text[index]), in: encoding, alternates: alternates,
                                                                hl7Escape: hl7Escape, lenient: false) == nil {
                throw .characterNotWritable(utf16Offset: offset(index))
            }
            throw .characterNotWritable(utf16Offset: utf16Base)
        }
        return bytes
    }
}
