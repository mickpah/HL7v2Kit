// PORTABLE KERNEL — keep this file Foundation-free and byte/character-level.
// A future Rust/Go port translates this file directly. No NSRegularExpression,
// NSString, DateFormatter, CharacterSet, locale-aware ops, protocols, or
// generics in the parse path. `Data` only at the edges (to/from [UInt8]).
// See docs/design/architecture-decisions.md#adr-006-portable-core-boundary

// Serializer.swift
// Converts a Message back to wire bytes. The round-trip pair for Parser.

import Foundation

/// Internal-style namespace for serialisation. Public surface is
/// `Message.serialize()`.
enum Serializer {
    static func serialize(_ message: Message, keepingSegmentTerminators: Bool = false) -> Data {
        var lines: [String] = []
        let enc = message.encodingCharacters

        for segment in message.segments {
            // Mirror of Parser.isSeparatorSegment: MSH / BHS / FHS carry the field
            // separator as field 1 and the encoding characters as field 2.
            let isMSH = Parser.isSeparatorSegment(segment.segmentID)
            lines.append(serializeSegment(segment, encoding: enc, isMSH: isMSH))
        }

        // HL7 spec: segments separated by \r. The final \r is the input's (P00 S1-1). Kept, each
        // segment's own terminator as read (#63); a list that is not one per segment writes \r,
        // and so does a message with no segments, whose final \r is all it writes.
        let ends = keepingSegmentTerminators && !lines.isEmpty && message.segmentTerminators.count == lines.count
            ? message.segmentTerminators.map(\.rawValue) : nil
        let body: String
        if let ends {
            var text = ""
            for (i, line) in lines.enumerated() {
                text += line
                if i < lines.count - 1 || message.trailingSegmentTerminator { text += ends[i] }
            }
            body = text
        } else {
            body = lines.joined(separator: "\r") + (message.trailingSegmentTerminator ? "\r" : "")
        }
        return encoded(body, for: message) ?? Data(body.utf8)
    }

    /// `text` in `message`'s character sets, or nil when they cannot write it. A switched message (alternates
    /// declared, or an ISO 2022 default) is written with the escapes, in the sets MSH-18 names, starting and ending in
    /// the default set; a character no declared set writes becomes `?`, the rest keeping its bytes (#73; owner, 2 Dec).
    /// `serialize(keepingBytesOf:)` writes each changed value with it (#82).
    static func encoded(_ text: String, for message: Message) -> Data? {
        encoded(text, in: message.characterEncoding, alternates: message.alternateCharacterSets,
                hl7Escape: hl7Escape(of: message), lenient: true)
    }

    /// HL7's escape character where `message` switches by HL7's escapes: where MSH-20 names 2.3, or, MSH-20 naming
    /// none (v2.3), where the parse saw them.
    static func hl7Escape(of message: Message) -> Character? {
        (message.characterSetSwitching ?? message.switchingRead) == .hl7Escapes ? message.encodingCharacters.escapeCharacter : nil
    }

    /// Whether text in `encoding` with `alternates` is written with switching escapes: alternates declared, or an
    /// ISO 2022 default.
    static func switches(_ encoding: CharacterEncoding, alternates: [CharacterEncoding]) -> Bool {
        ISO2022.switches(under: encoding) && (ISO2022.base(of: encoding) != encoding || !alternates.isEmpty)
    }

    /// `text` in these sets, or nil when they cannot write it. Not `lenient` (`SourceMap.bytes(for:)`, #80), a
    /// character no declared set writes gives nil rather than `?`.
    static func encoded(_ text: String, in encoding: CharacterEncoding, alternates: [CharacterEncoding],
                        hl7Escape: Character?, lenient: Bool) -> Data? {
        if switches(encoding, alternates: alternates) {
            if let bytes = ISO2022.encode(text, defaultSet: encoding, alternates: alternates,
                                          hl7Escape: hl7Escape, lenient: lenient) {
                return bytes
            }
            if !lenient { return nil }
        }
        return encoding.encode(text)
    }

    // Internal: `Segment.wireText(encoding:)` writes one line with it (#62), passing `msh2` when
    // the stored MSH-2 is not the literal of the encoding it writes under.
    static func serializeSegment(
        _ segment: Segment,
        encoding enc: EncodingCharacters,
        isMSH: Bool,
        msh2: String? = nil
    ) -> String {
        let id = segment.segmentID
        let fields = segment.fields

        // Build the field strings from index 1 onwards (index 0 is the segment ID).
        var fieldStrings: [String] = []
        for (i, field) in fields.enumerated() {
            if i == 0 { continue }   // segment ID is emitted as the prefix
            if isMSH && i == 1 {
                // MSH-1 is the field separator itself, emitted as part of the
                // header, not as a value between separators.
                continue
            }
            if isMSH && i == 2 {
                // MSH-2 is the encoding characters' literal (four, or five with the truncation character), emitted directly.
                fieldStrings.append(msh2 ?? field.stringValue ?? enc.msh2String)
                continue
            }
            fieldStrings.append(serializeField(field, encoding: enc))
        }

        let sep = String(enc.fieldSeparator)
        if isMSH {
            // "MSH" + sep + (MSH-2 value) + sep + rest...
            // MSH-2 is in fieldStrings[0] now (since we skipped i==1).
            // A BHS or FHS that kept no field (a bare line) is written as its ID alone; an MSH
            // with MSH-2 missing is written with the default.
            if fieldStrings.isEmpty {
                return fields.count <= 1 && id != "MSH" ? id : id + sep + enc.msh2String
            }
            let msh2 = fieldStrings[0]
            let rest = fieldStrings.dropFirst()
            if rest.isEmpty {
                return id + sep + msh2
            }
            return id + sep + msh2 + sep + rest.joined(separator: sep)
        } else {
            if fieldStrings.isEmpty {
                return id
            }
            return id + sep + fieldStrings.joined(separator: sep)
        }
    }

    // Internal: the editor reads MSH-18 as the parser does, from this raw text (P00 S3).
    static func serializeField(_ field: Field, encoding enc: EncodingCharacters) -> String {
        field.repetitions
            .map { serializeRepetition($0, encoding: enc) }
            .joined(separator: String(enc.repetitionSeparator))
    }

    static func serializeRepetition(_ rep: Repetition, encoding enc: EncodingCharacters) -> String {
        rep.components
            .map { serializeComponent($0, encoding: enc) }
            .joined(separator: String(enc.componentSeparator))
    }

    static func serializeComponent(_ comp: Component, encoding enc: EncodingCharacters) -> String {
        comp.subcomponents
            .map { EscapeSequences.wireForm(of: $0, encoding: enc) }
            .joined(separator: String(enc.subcomponentSeparator))
    }
}
