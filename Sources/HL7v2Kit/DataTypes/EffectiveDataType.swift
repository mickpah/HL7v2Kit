// EffectiveDataType.swift
// The data type a field is read as: its printed type, or, for a field the standard prints as
// varying, the type its governing field names (#57). The Validator reads every field through
// this, so a viewer and the validator cannot disagree.

extension DataTypeGrammarTable {
    /// The data type field `field` (1-based) of `segment` is read as under `version`, as the
    /// ``Validator`` reads it: the field's printed type, or, for a field the standard prints as
    /// varying (`varies`, `*`), the type its governing field in the same segment names.
    ///
    /// - OBX-5 is the type OBX-2 names (v2.5.1 section 7.4.2.2).
    /// - Each repetition of MFE-4 is the type the same repetition of MFE-5 names, and each
    ///   repetition of MFA-5 the type the same repetition of MFA-6 names: "the data type of each
    ///   repetition ... is specified by the corresponding repetition" (v2.5.1 sections 8.5.2.4
    ///   and 8.5.3.5). For OBX-5, `repetition` is ignored.
    ///
    /// The governing value counts when it is a single value that names a data type the version
    /// defines: a code its HL7 Table 0440 (Data Types) lists, or, on v2.3 and v2.3.1, which print
    /// no Table 0440, its Table 0125 (Value Type). Table 0355, MFE-5's, may be extended locally
    /// with other HL7 data types (v2.5.1 section 8.5.2.5), and v2.7.1's Table 0125 does not list
    /// CSU though the version defines it. A code is compared as the version compares coded values
    /// (from v2.9 a trailing blank is dropped). Whether the code is one the governing field's own
    /// table allows is the code-table check's question, not this one's.
    ///
    /// `nil` for a field the segment's grammar does not print, and for a varying field whose
    /// governing value is empty, has components or subcomponents, names no data type of the
    /// version, or does not exist (OBX-2, which does not repeat, is read in its first
    /// repetition; MFE-5 and MFA-6 have none past their own count). The last covers RDT-1 (typed by a column of the query's RCD segment),
    /// OMC-9 (v2.8.2, whose segment names no type for it) and MFE-4 on v2.3 (which prints no
    /// MFE-5). The validator checks nothing type-specific in such a field.
    ///
    /// Pass the type to ``grammar(_:version:)`` for its components; a primitive such as NM or
    /// ST has no component grammar.
    public static func effectiveDataType(in segment: Segment, field: Int, repetition: Int = 1,
                                         version: Version) -> String? {
        guard let grammar = SegmentGrammarTable.grammar(segment.segmentID, version: version.grammarVersion)?
            .fields.first(where: { $0.index == field }) else { return nil }
        return effectiveDataType(of: grammar, in: segment, repetition: repetition, version: version)
    }

    // The type the field `grammar` describes is read as in `segment`; nil for a varying field
    // that does not resolve. The Validator's own reading, so the public one cannot drift from it.
    static func effectiveDataType(of grammar: FieldGrammar, in segment: Segment, repetition: Int,
                                  version: Version) -> String? {
        guard ["varies", "Varies", "*", "Variable"].contains(grammar.dataType) else { return grammar.dataType }
        guard let (index, paired) = governingField(of: segment.segmentID, grammar.index),
              let field = segment.field(index) else { return nil }
        let at = paired ? repetition : 1
        guard at >= 1, at <= field.repetitions.count,
              let code = field.repetitions[at - 1].stringValue, !code.isEmpty else { return nil }
        let type = version.comparisonValue(code)
        let defined = HL7TableRegistry.table("0440", resolving: version) ?? HL7TableRegistry.table("0125", resolving: version)
        return defined?.codes.contains(type) == true ? type : nil
    }

    // The field of the same segment that names a varying field's type, and whether it does so
    // repetition by repetition.
    private static func governingField(of segmentID: String, _ field: Int) -> (index: Int, paired: Bool)? {
        switch (segmentID, field) {
        case ("OBX", 5): (2, false)
        case ("MFE", 4): (5, true)
        case ("MFA", 5): (6, true)
        default: nil
        }
    }
}
