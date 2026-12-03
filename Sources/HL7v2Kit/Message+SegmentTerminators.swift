// Message+SegmentTerminators.swift
// The terminator each segment had as read, and the call that writes it back (#63).

import Foundation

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

extension Message {
    /// The message's bytes, as ``serialize()`` writes them, with each segment ended by the
    /// terminator it had as read (``segmentTerminators``) when `keepingSegmentTerminators` is
    /// true. A message parsed from a file with `\n` or `\r\n` line ends, mixed ones too, and
    /// edited with ``set(_:at:)``, comes back with its own line ends and only the edited value
    /// changed. Whether a terminator follows the last segment is ``trailingSegmentTerminator``'s
    /// say. A message built in code writes `\r`, and `false` gives ``serialize()``. Blank lines
    /// and a byte-order mark are not kept (see <doc:RoundTripGuarantee>); ``serialize(keepingBytesOf:)`` keeps them,
    /// and every value an edit did not touch, as read.
    public func serialize(keepingSegmentTerminators: Bool) -> Data {
        Serializer.serialize(self, keepingSegmentTerminators: keepingSegmentTerminators)
    }
}
