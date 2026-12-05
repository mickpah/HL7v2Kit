# Conformance profiles

State the rules of your own implementation guide as data, pass them to the validator, and get findings that
cite your document.

## Overview

The HL7 standard leaves much to agreement between sites: which optional fields a guide requires, which codes
it admits, how an identifier is formed. A ``ConformanceProfile`` states such rules. Build one in code or load
one from JSON, and pass it to ``Validator/init(options:locale:profiles:)``:

```swift
let profile = try ConformanceProfile(json: Data(contentsOf: url))
let report = Validator(profiles: [profile]).validate(message)

for issue in report.issues {
    if case .profile(let id)? = issue.citation?.source {
        print(id, issue.citation?.rules ?? [], issue.citation?.section ?? "", issue.message)
    }
}
```

Three things hold for every profile:

- **It only adds findings.** A profile cannot relax, replace or silence a rule of the standard or of a
  localisation. A length it states is checked beside the standard's, not in place of it.
- **It applies to the versions it lists, and to no others.** A message validated as another version is not
  checked against it. A bare `2.7` or `2.8` is validated as v2.7.1 or v2.8.2, so a profile that lists either
  form applies to both.
- **It is checked when it is made.** Both initialisers run the same checks and throw a
  ``ConformanceProfileError`` naming the rule at fault. A profile that exists is one the validator can run.

Profiles run in the order given, after the standard's rules and the locale's. ``BatchValidator/init(options:locale:profiles:)``
applies them to each message and to the fields of the FHS, BHS, BTS and FTS segments, read as the version of
the first message they enclose; a profile has no rule over the file as a whole.

## The format

A JSON object. Indices count from 1, as HL7 numbers them.

```json
{
  "format": "hl7v2kit-conformance-profile",
  "formatVersion": 1,
  "id": "example.lab-results",
  "title": "Example laboratory results guide",
  "versions": ["2.5.1"],
  "rules": [
    { "id": "LAB-001", "kind": "required", "field": "PID-8",
      "when": "messageCode = ORU",
      "citation": { "section": "4.2", "page": "17", "summary": "Sex is required on results" } },
    { "id": "LAB-002", "kind": "prohibited", "field": "PID-19", "severity": "warning" },
    { "id": "LAB-003", "kind": "requiredComponents", "field": "OBR-4", "components": [1, 3] },
    { "id": "LAB-004", "kind": "valueSet", "field": "OBX-11", "values": ["F", "C", "P"] },
    { "id": "LAB-005", "kind": "valueSet", "field": "PV1-2", "table": "0004" },
    { "id": "LAB-006", "kind": "pattern", "field": "PID-3", "component": 1, "prefix": "MRN", "digits": 8 },
    { "id": "LAB-007", "kind": "length", "field": "OBX-5", "max": 4000 },
    { "id": "LAB-008", "kind": "cardinality", "segment": "OBX", "within": "OBR", "min": 1, "max": 50 }
  ]
}
```

| Key | Meaning |
| --- | --- |
| `format`, `formatVersion` | `"hl7v2kit-conformance-profile"` and `1`. Anything else fails the load. |
| `id` | The profile's identifier: 1 to 64 letters, digits, `.`, `-` or `_`. A finding reports it as ``IssueCitation/Source/profile(_:)``. |
| `title` | Optional, for people. |
| `versions` | The HL7 versions the profile is written for, as MSH-12 writes them. At least one. |
| `rules` | The rules, at most 10,000. At most 32 may speak of one field, and at most 1,000 may be `cardinality` rules. |

Every rule takes these keys:

| Key | Meaning |
| --- | --- |
| `id` | Required and unique in the profile, formed as the profile's is. It is the finding's `localeRule` and the one entry of its citation's ``IssueCitation/rules``. |
| `kind` | One of the seven below. |
| `when` | Optional. A condition in the validator's condition language (<doc:Validation#Conditional-field-DSL>), at most 2,000 characters, parsed at load. The rule applies where it is true; where it is false, or cannot be decided from the message, the rule is silent. |
| `severity` | Optional: `error` (the default), `warning` or `info`. |
| `citation` | Optional: `section`, `page` and `summary`, each at most 200 characters, carried to the finding's ``IssueCitation`` as given. |

| `kind` | Its keys | Fires when |
| --- | --- | --- |
| `required` | `field` | the field is empty |
| `prohibited` | `field` | the field is valued |
| `requiredComponents` | `field`, `components` | the field is populated and a listed component is empty, in any repetition |
| `valueSet` | `field`; `values` or `table`; optional `component`, `subcomponent` | in a populated field, the value is not one of `values` (at most 2,000), or not in HL7 table `table` for the message's version. Values declared for that table in ``ValidationOptions/localTableExtensions`` are admitted. Without `component` the field's first component is read. An empty component of a populated field is a value outside the set. |
| `pattern` | `field`; `prefix`, `digits` or both; optional `component`, `allowEmpty` | in a populated field, the value is not `prefix` followed by exactly `digits` digits, 0 to 9. An empty component fails unless `allowEmpty` is true. There are no regular expressions. |
| `length` | `field`, `max`; optional `component` | a value is longer than `max` characters |
| `cardinality` | `segment`; `min`, `max` or both; optional `within`, `matching` | the number of `segment` segments in the message, or in each `ORC` or `OBR` group when `within` names one, is outside the range. The groups are those the version's message structure gives. `matching` is a condition; only segments that meet it are counted. |

A `field` is written `PID-8`. It must be a field the segment has in every listed version: a rule on `PID-45`
could never fire, so it is refused with ``ConformanceProfileError/fieldNotDefined(rule:field:version:)``. In code the same rules are ``ConformanceProfile/Rule`` values with a
``ConformanceProfile/Kind``; a `valueSet` with a `table` is ``ConformanceProfile/Kind/valueSetFromTable(_:component:subcomponent:table:)``.

The repository carries the format as a JSON Schema, `docs/conformance-profile-v1.schema.json`, for editors and
pipelines. The schema checks form only; the loader also checks that each condition parses, that rule
identifiers are unique, that a `field` and a `table` are defined in every listed version, that a `pattern` has
a prefix or a digit count, that a `cardinality` has a bound, and the two limits on rules of one kind.

## What a finding carries

- **Code:** ``IssueCode/profileConstraintViolation(localeRule:)`` with the rule's identifier. A `cardinality`
  rule reports ``IssueCode/segmentCardinalityBelowMinimum(segmentID:minCount:actual:groupScope:)`` or
  ``IssueCode/segmentCardinalityAboveMaximum(segmentID:maxCount:actual:groupScope:)``.
- **Citation:** source ``IssueCitation/Source/profile(_:)`` with the profile's identifier, the rule's identifier
  in ``IssueCitation/rules``, and the rule's own section, page and summary. This is how a caller's finding is
  told from the standard's or a localisation's, whatever its code.
- **Severity:** the rule's. A `cardinality` finding is an error whatever severity its rule gives.
- **Message:** a field rule's begins "Profile" (never "AU profile") and names the location. Read the rule from
  the code or the citation, not from the message.

## Loading a document from outside

A profile document is input, and is treated as such. The loader reads UTF-8, at most 4 MB nested at most 16 deep,
takes no regular expression, bounds every list and string, and throws a ``ConformanceProfileError`` for every
fault; it does not trap. An error quotes at most 64 Unicode scalars of the document.

The limits on rules bound the validator's work too: a field costs at most 32 passes however large the
profile, and a count is made at most 1,000 times per group. A profile at every limit at once makes a long
message several times slower to validate, not hundreds of times.

A key the format does not give fails the load, wherever it sits: a misspelt `when` that silently applied its
rule to every message would be worse than no rule. The path in ``ConformanceProfileError/malformed(path:reason:)``
counts list positions from 0: `rules[2].component` is in the third rule.

## Gotchas

- **A `required` rule speaks of a field, not its segment.** Where the segment is absent the rule is silent.
  To require the segment, add a `cardinality` rule with `min` of 1.
- **A segment the version does not define is not checked.** A rule on a field of a Z-segment applies only
  where the caller supplies that segment's grammar in ``ValidationOptions/zSegmentGrammars``.
- **A field only a localisation adds is not a field of the version.** A rule on one is refused, even where the
  validator will run with that localisation.
- **A key given twice in one object is read once.** Which of the two is not defined: the JSON reader chooses
  before the loader sees the document, so the repeat cannot be refused.
- **Two profiles may share an identifier,** and the validator will not object. Their findings then cite the
  same source, and nobody can tell which profile spoke. Give each its own.

## What version 1 cannot say

Each of these is a registered limitation (<doc:Validation#Blocking>), not a silent gap. A rule that needs one
cannot be written in a profile yet:

- new fields on a segment, and a caller's own message structures;
- uniqueness of a value across segments;
- prohibited escape sequences;
- OBX-4 sub-ID trees;
- one component's value depending on another's, and paired components;
- the order of segments within a group;
- relaxing a rule of the standard or of a localisation;
- regular expressions.

The standard's own message profile format (the XML of v2.5.1 section 2.12) is not read. The Australian
localisation (<doc:AustralianLocalisation>) is not written in this format and is not replaced by it; it uses
rules of every kind in the list above.

## Topics

### Profiles

- ``ConformanceProfile``
- ``ConformanceProfileError``
- ``Validator/init(options:locale:profiles:)``
- ``BatchValidator/init(options:locale:profiles:)``
