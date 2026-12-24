// A bounded JSON reader and writer for the VM's structured adapter boundary.
//
// The trusted VM stays dependency-minimal, as `target-spec.md` §7 asks (its
// one crate is for access control lists and for giving a new file its name,
// `dec.vm-system-calls`), so the adapter parses its own transport rather than
// pulling a serialisation crate into the trusted
// computing base. The grammar accepted here is deliberately narrower than
// RFC 8259: numbers are integers only, duplicate object members are rejected,
// and input size is bounded, and with it nesting, which takes no native stack
// to read or to drop. Nothing in this file can change a semantic outcome: an adapter turns the parsed request into
// canonical image bytes and hands those to the same decoder every other
// caller uses.

/// The JSON value grammar this boundary accepts.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Json {
    /// The literal `null`.
    Null,
    /// A boolean literal.
    Bool(bool),
    /// An integer. Fractions and exponents are rejected, so a value that
    /// round-trips here is exact.
    Int(i64),
    /// A string with the standard escape set.
    Str(String),
    /// An array, in document order.
    Array(Vec<Json>),
    /// An object, in document order, with no repeated member name.
    Object(Vec<(String, Json)>),
    /// A document that is rendered already, for a value too deep to build as
    /// one of these. The reader never gives one.
    Raw(String),
}

/// Why a document was refused. Every case is a refusal, never a repair.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JsonError {
    /// The bytes are not a document in the accepted grammar.
    Malformed,
    /// An object repeated a member name.
    DuplicateMember,
    /// The document exceeded the byte bound.
    TooLarge,
    /// A number was fractional, exponential, or outside `i64`.
    UnsupportedNumber,
}

impl JsonError {
    /// A stable code for this refusal.
    pub fn stable_code(self) -> &'static str {
        match self {
            Self::Malformed => "malformed-json",
            Self::DuplicateMember => "duplicate-member",
            Self::TooLarge => "input-too-large",
            Self::UnsupportedNumber => "unsupported-number",
        }
    }
}

impl Drop for Json {
    /// Drops what is inside however deep it nests.
    fn drop(&mut self) {
        fn empty(value: &mut Json, pending: &mut Vec<Json>) {
            match value {
                Json::Array(items) => pending.append(items),
                Json::Object(members) => {
                    pending.extend(members.drain(..).map(|(_, value)| value));
                }
                _ => {}
            }
        }
        let mut pending = Vec::new();
        empty(self, &mut pending);
        while let Some(mut value) = pending.pop() {
            empty(&mut value, &mut pending);
        }
    }
}

impl Json {
    /// The member named `name`, when this is an object that carries it.
    pub fn member(&self, name: &str) -> Option<&Json> {
        match self {
            Self::Object(members) => members
                .iter()
                .find(|(key, _)| key == name)
                .map(|(_, value)| value),
            _ => None,
        }
    }

    /// The member names of an object, in document order.
    pub fn member_names(&self) -> Vec<&str> {
        match self {
            Self::Object(members) => members.iter().map(|(key, _)| key.as_str()).collect(),
            _ => Vec::new(),
        }
    }
}

struct Reader1<'a> {
    bytes: &'a [u8],
    cursor: usize,
}

impl<'a> Reader1<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, cursor: 0 }
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.cursor).copied()
    }

    fn bump(&mut self) -> Option<u8> {
        let byte = self.peek()?;
        self.cursor += 1;
        Some(byte)
    }

    fn skip_whitespace(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.cursor += 1;
        }
    }

    fn expect(&mut self, byte: u8) -> Result<(), JsonError> {
        if self.bump() == Some(byte) {
            Ok(())
        } else {
            Err(JsonError::Malformed)
        }
    }

    /// Reads the bracket at the cursor, and `end` too if nothing is between.
    fn is_empty_pair(&mut self, end: u8) -> bool {
        self.cursor += 1;
        self.skip_whitespace();
        let empty = self.peek() == Some(end);
        self.cursor += usize::from(empty);
        empty
    }

    fn literal(&mut self, word: &[u8]) -> Result<(), JsonError> {
        if self.bytes.len() < self.cursor + word.len()
            || &self.bytes[self.cursor..self.cursor + word.len()] != word
        {
            return Err(JsonError::Malformed);
        }
        self.cursor += word.len();
        Ok(())
    }
}

/// Parses one JSON document, refusing anything outside the accepted grammar.
/// One of more than `MAX_INPUT_BYTES` bytes is refused.
pub fn parse_json(input: &str) -> Result<Json, JsonError> {
    parse_json_within(input, MAX_INPUT_BYTES)
}

/// `parse_json` with the caller's bound on the bytes of the document.
pub fn parse_json_within(input: &str, max_bytes: usize) -> Result<Json, JsonError> {
    if input.len() > max_bytes {
        return Err(JsonError::TooLarge);
    }
    let mut reader = Reader1::new(input.as_bytes());
    let value = parse_value(&mut reader)?;
    reader.skip_whitespace();
    if reader.cursor != reader.bytes.len() {
        return Err(JsonError::Malformed);
    }
    Ok(value)
}

/// A value that contains the one being read.
enum OpenJson {
    Array(Vec<Json>),
    Object {
        members: Vec<(String, Json)>,
        /// The names so far, in a set, so that a large object costs
        /// O(n log n) to check for repeats and not a scan for each name.
        names: alloc::collections::BTreeSet<String>,
        /// The name of the member being read.
        name: String,
    },
}

/// Reads one value without native recursion. Only the size of the document
/// bounds how deep it nests (`parse_json`).
fn parse_value(reader: &mut Reader1<'_>) -> Result<Json, JsonError> {
    let mut open: Vec<OpenJson> = Vec::new();
    loop {
        reader.skip_whitespace();
        let mut done = match reader.peek().ok_or(JsonError::Malformed)? {
            b'n' => reader.literal(b"null").map(|()| Json::Null)?,
            b't' => reader.literal(b"true").map(|()| Json::Bool(true))?,
            b'f' => reader.literal(b"false").map(|()| Json::Bool(false))?,
            b'"' => Json::Str(parse_string(reader)?),
            b'[' => {
                if !reader.is_empty_pair(b']') {
                    open.push(OpenJson::Array(Vec::new()));
                    continue;
                }
                Json::Array(Vec::new())
            }
            b'{' => {
                if !reader.is_empty_pair(b'}') {
                    let mut names = alloc::collections::BTreeSet::new();
                    let name = parse_member_name(reader, &mut names)?;
                    open.push(OpenJson::Object {
                        members: Vec::new(),
                        names,
                        name,
                    });
                    continue;
                }
                Json::Object(Vec::new())
            }
            b'-' | b'0'..=b'9' => parse_number(reader)?,
            _ => return Err(JsonError::Malformed),
        };
        // Puts what is done where it belongs, and ends each value that ends
        // with it.
        loop {
            let Some(top) = open.last_mut() else {
                return Ok(done);
            };
            reader.skip_whitespace();
            let next = reader.bump();
            match top {
                OpenJson::Array(items) => {
                    items.push(done);
                    match next {
                        Some(b',') => break,
                        Some(b']') => {}
                        _ => return Err(JsonError::Malformed),
                    }
                }
                OpenJson::Object {
                    members,
                    names,
                    name,
                } => {
                    members.push((core::mem::take(name), done));
                    match next {
                        Some(b',') => {
                            *name = parse_member_name(reader, names)?;
                            break;
                        }
                        Some(b'}') => {}
                        _ => return Err(JsonError::Malformed),
                    }
                }
            }
            done = match open.pop() {
                Some(OpenJson::Array(items)) => Json::Array(items),
                Some(OpenJson::Object { members, .. }) => Json::Object(members),
                None => return Err(JsonError::Malformed),
            };
        }
    }
}

/// The name of a member and the colon after it. A repeated name is refused.
fn parse_member_name(
    reader: &mut Reader1<'_>,
    names: &mut alloc::collections::BTreeSet<String>,
) -> Result<String, JsonError> {
    reader.skip_whitespace();
    let name = parse_string(reader)?;
    if !names.insert(name.clone()) {
        return Err(JsonError::DuplicateMember);
    }
    reader.skip_whitespace();
    reader.expect(b':')?;
    Ok(name)
}

fn parse_string(reader: &mut Reader1<'_>) -> Result<String, JsonError> {
    reader.expect(b'"')?;
    let mut decoded = String::new();
    loop {
        match reader.bump().ok_or(JsonError::Malformed)? {
            b'"' => return Ok(decoded),
            b'\\' => decoded.push(parse_escape(reader)?),
            byte if byte < 0x20 => return Err(JsonError::Malformed),
            byte if byte < 0x80 => decoded.push(byte as char),
            byte => decoded.push(parse_utf8_tail(reader, byte)?),
        }
    }
}

fn parse_escape(reader: &mut Reader1<'_>) -> Result<char, JsonError> {
    match reader.bump().ok_or(JsonError::Malformed)? {
        b'"' => Ok('"'),
        b'\\' => Ok('\\'),
        b'/' => Ok('/'),
        b'b' => Ok('\u{8}'),
        b'f' => Ok('\u{c}'),
        b'n' => Ok('\n'),
        b'r' => Ok('\r'),
        b't' => Ok('\t'),
        b'u' => {
            let scalar = parse_hex4(reader)?;
            match scalar {
                // A high surrogate must be followed immediately by an escaped
                // low surrogate; the pair denotes one supplementary scalar,
                // which is how RFC 8259 spells characters outside the BMP.
                0xD800..=0xDBFF => {
                    if reader.bump() != Some(b'\\') || reader.bump() != Some(b'u') {
                        return Err(JsonError::Malformed);
                    }
                    let low = parse_hex4(reader)?;
                    if !(0xDC00..=0xDFFF).contains(&low) {
                        return Err(JsonError::Malformed);
                    }
                    char::from_u32(0x10000 + ((scalar - 0xD800) << 10) + (low - 0xDC00))
                        .ok_or(JsonError::Malformed)
                }
                // A lone or inverted half never denotes a scalar value; it is
                // refused rather than replaced.
                0xDC00..=0xDFFF => Err(JsonError::Malformed),
                _ => char::from_u32(scalar).ok_or(JsonError::Malformed),
            }
        }
        _ => Err(JsonError::Malformed),
    }
}

fn parse_hex4(reader: &mut Reader1<'_>) -> Result<u32, JsonError> {
    let mut scalar = 0u32;
    for _ in 0..4 {
        let byte = reader.bump().ok_or(JsonError::Malformed)?;
        let digit = match byte {
            b'0'..=b'9' => u32::from(byte - b'0'),
            b'a'..=b'f' => u32::from(byte - b'a') + 10,
            b'A'..=b'F' => u32::from(byte - b'A') + 10,
            _ => return Err(JsonError::Malformed),
        };
        scalar = scalar * 16 + digit;
    }
    Ok(scalar)
}

fn parse_utf8_tail(reader: &mut Reader1<'_>, lead: u8) -> Result<char, JsonError> {
    let width = match lead {
        0xC2..=0xDF => 1,
        0xE0..=0xEF => 2,
        0xF0..=0xF4 => 3,
        _ => return Err(JsonError::Malformed),
    };
    let start = reader.cursor - 1;
    for _ in 0..width {
        let byte = reader.bump().ok_or(JsonError::Malformed)?;
        if !(0x80..=0xBF).contains(&byte) {
            return Err(JsonError::Malformed);
        }
    }
    core::str::from_utf8(&reader.bytes[start..reader.cursor])
        .map_err(|_| JsonError::Malformed)?
        .chars()
        .next()
        .ok_or(JsonError::Malformed)
}

fn parse_number(reader: &mut Reader1<'_>) -> Result<Json, JsonError> {
    let start = reader.cursor;
    if reader.peek() == Some(b'-') {
        reader.cursor += 1;
    }
    let digits = reader.cursor;
    while matches!(reader.peek(), Some(b'0'..=b'9')) {
        reader.cursor += 1;
    }
    if reader.cursor == digits {
        return Err(JsonError::Malformed);
    }
    // Reject a leading zero, a fraction, and an exponent: a value accepted
    // here has exactly one textual form, so a request cannot smuggle a
    // rounding difference past the adapter.
    if reader.bytes[digits] == b'0' && reader.cursor - digits > 1 {
        return Err(JsonError::Malformed);
    }
    if matches!(reader.peek(), Some(b'.' | b'e' | b'E')) {
        return Err(JsonError::UnsupportedNumber);
    }
    core::str::from_utf8(&reader.bytes[start..reader.cursor])
        .map_err(|_| JsonError::Malformed)?
        .parse::<i64>()
        .map(Json::Int)
        .map_err(|_| JsonError::UnsupportedNumber)
}

/// Renders a value in the canonical compact form: no whitespace, members in
/// the order they were built, and the minimal escape set.
pub fn render_json(value: &Json) -> String {
    let mut rendered = String::new();
    write_json(&mut rendered, value);
    rendered
}

fn write_json(out: &mut String, value: &Json) {
    /// What is still to come of an array or an object that is being written.
    enum Rest<'a> {
        Items(core::slice::Iter<'a, Json>),
        Members(core::slice::Iter<'a, (String, Json)>),
    }
    let mut open: Vec<(Rest<'_>, bool)> = Vec::new();
    let mut value = value;
    loop {
        match value {
            Json::Null => out.push_str("null"),
            Json::Bool(true) => out.push_str("true"),
            Json::Bool(false) => out.push_str("false"),
            Json::Int(number) => out.push_str(&number.to_string()),
            Json::Str(text) => write_json_string(out, text),
            Json::Raw(text) => out.push_str(text),
            Json::Array(items) => {
                out.push('[');
                open.push((Rest::Items(items.iter()), true));
            }
            Json::Object(members) => {
                out.push('{');
                open.push((Rest::Members(members.iter()), true));
            }
        }
        value = loop {
            let Some((rest, first)) = open.last_mut() else {
                return;
            };
            let (next, end) = match rest {
                Rest::Items(items) => (items.next().map(|item| (None, item)), ']'),
                Rest::Members(members) => {
                    let next = members.next().map(|(name, item)| (Some(name), item));
                    (next, '}')
                }
            };
            let Some((name, item)) = next else {
                out.push(end);
                open.pop();
                continue;
            };
            if !core::mem::take(first) {
                out.push(',');
            }
            if let Some(name) = name {
                write_json_string(out, name);
                out.push(':');
            }
            break item;
        };
    }
}

fn write_json_string(out: &mut String, text: &str) {
    out.push('"');
    for character in text.chars() {
        match character {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            control if (control as u32) < 0x20 => {
                out.push_str("\\u");
                for shift in [12, 8, 4, 0] {
                    let digit = ((control as u32) >> shift) & 0xF;
                    out.push(char::from_digit(digit, 16).unwrap_or('0'));
                }
            }
            other => out.push(other),
        }
    }
    out.push('"');
}
