// Message+SegmentTerminators.swift
// The terminator each segment had as read (#63).

/// The characters that ended a segment on the wire. HL7 v2 ends a segment with a carriage return;
/// under ``LineTerminatorPolicy/lenient`` the parser also accepts a line feed, and a carriage return
/// followed by a line feed, as text saved on another system carries. The raw value is the text written.
public enum SegmentTerminator: String, Sendable, Hashable, CaseIterable {
    /// `\r`, as HL7 v2 specifies.
    case carriageReturn = "\r"
    /// `\n`.
    case lineFeed = "\n"
    /// `\r\n`, one terminator.
    case carriageReturnLineFeed = "\r\n"
}
