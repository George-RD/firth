// The names of the primitives. `src/interpreter/Firth/Data.lean` gives the
// grammar and has the same reader and writer; the two test the same accepted
// and refused spellings.

/// The type of a data value, as a key spells it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DataType {
    Int,
    Bool,
    Unit,
    Text,
    /// The element type is shared, so that the rows of a sequence of sequences
    /// do not each hold a copy of it. The count is atomic because an image, and
    /// with it a `Value`, may move between threads.
    Seq(Arc<DataType>),
    /// A declared type by its canonical name, `Request` or `Pair(Int,Text)`.
    Named(Arc<str>),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IntOp {
    Add,
    Sub,
    Mul,
    Div,
    Mod,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CmpOp {
    Lt,
    Le,
    Gt,
    Ge,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BoolOp {
    And,
    Or,
    Not,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SeqOp {
    Empty,
    Len,
    At,
    Set,
    Push,
    Slice,
    Concat,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TextOp {
    Len,
    At,
    Slice,
    Concat,
    Lt,
    ToBytes,
    FromBytes,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NodeOp {
    Make,
    Get(u32),
    Put(u32),
}

/// The name of a primitive: the operation, and for a family indexed by type
/// the type it works at. A registry says which keys it has.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PrimKey {
    Int(IntOp),
    Cmp(CmpOp),
    Bool(BoolOp),
    Eq(DataType),
    Seq(SeqOp, DataType),
    Text(TextOp),
    Node(NodeOp, String, u32),
    CaseOf(String),
    Io(IoOp),
}

/// The keys with no arguments, and their spellings.
const PLAIN_KEYS: &[(&str, PrimKey)] = &[
    ("int.add", PrimKey::Int(IntOp::Add)),
    ("int.sub", PrimKey::Int(IntOp::Sub)),
    ("int.mul", PrimKey::Int(IntOp::Mul)),
    ("int.div", PrimKey::Int(IntOp::Div)),
    ("int.mod", PrimKey::Int(IntOp::Mod)),
    ("cmp.lt", PrimKey::Cmp(CmpOp::Lt)),
    ("cmp.le", PrimKey::Cmp(CmpOp::Le)),
    ("cmp.gt", PrimKey::Cmp(CmpOp::Gt)),
    ("cmp.ge", PrimKey::Cmp(CmpOp::Ge)),
    ("bool.and", PrimKey::Bool(BoolOp::And)),
    ("bool.or", PrimKey::Bool(BoolOp::Or)),
    ("bool.not", PrimKey::Bool(BoolOp::Not)),
    ("text.len", PrimKey::Text(TextOp::Len)),
    ("text.at", PrimKey::Text(TextOp::At)),
    ("text.slice", PrimKey::Text(TextOp::Slice)),
    ("text.concat", PrimKey::Text(TextOp::Concat)),
    ("text.lt", PrimKey::Text(TextOp::Lt)),
    ("text.to-bytes", PrimKey::Text(TextOp::ToBytes)),
    ("text.from-bytes", PrimKey::Text(TextOp::FromBytes)),
    ("io.read-line", PrimKey::Io(IoOp::ReadLine)),
    ("io.read-all", PrimKey::Io(IoOp::ReadAll)),
    ("io.write-out", PrimKey::Io(IoOp::WriteOut)),
    ("io.write-err", PrimKey::Io(IoOp::WriteErr)),
    ("io.arg-count", PrimKey::Io(IoOp::ArgCount)),
    ("io.arg", PrimKey::Io(IoOp::Arg)),
    ("io.read-file", PrimKey::Io(IoOp::ReadFile)),
    ("io.write-file", PrimKey::Io(IoOp::WriteFile)),
];

const SEQ_KEYS: &[(&str, SeqOp)] = &[
    ("seq.empty", SeqOp::Empty),
    ("seq.len", SeqOp::Len),
    ("seq.at", SeqOp::At),
    ("seq.set", SeqOp::Set),
    ("seq.push", SeqOp::Push),
    ("seq.slice", SeqOp::Slice),
    ("seq.concat", SeqOp::Concat),
];

/// How deep the parentheses of a spelling may nest. `KeyReader` recurses once
/// for each, and an image may be hostile.
const MAX_TYPE_NESTING: usize = MAX_NESTING;

/// The names no declared type can have: those of the built-in types, `World`
/// included, which is no data type.
const RESERVED_TYPE_NAMES: &[&str] = &["Int", "Bool", "Unit", "Text", "Seq", "World"];

impl DataType {
    /// How deep the parentheses of the type's spelling nest: those of `Seq`
    /// and those in the name of a declared type. Counted without recursion.
    fn nesting(&self) -> usize {
        let mut depth = 0;
        let mut data_type = self;
        while let Self::Seq(element) = data_type {
            depth += 1;
            data_type = element;
        }
        let Self::Named(name) = data_type else {
            return depth;
        };
        let (mut open, mut deepest) = (0_usize, 0);
        for byte in name.bytes() {
            match byte {
                b'(' => open += 1,
                b')' => open = open.saturating_sub(1),
                _ => {}
            }
            deepest = deepest.max(open);
        }
        depth + deepest
    }
}

/// The type inside every `Seq`.
fn innermost(mut data_type: &DataType) -> &DataType {
    while let DataType::Seq(element) = data_type {
        data_type = element;
    }
    data_type
}

impl core::fmt::Display for DataType {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            Self::Int => out.write_str("Int"),
            Self::Bool => out.write_str("Bool"),
            Self::Unit => out.write_str("Unit"),
            Self::Text => out.write_str("Text"),
            Self::Seq(element) => write!(out, "Seq({element})"),
            Self::Named(name) => write!(out, "@{name}"),
        }
    }
}

impl core::fmt::Display for PrimKey {
    fn fmt(&self, out: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            Self::Eq(data_type) => write!(out, "eq[{data_type}]"),
            Self::Seq(op, element) => {
                let head = SEQ_KEYS.iter().find(|(_, known)| known == op);
                write!(out, "{}[{element}]", head.map_or("seq", |(head, _)| head))
            }
            Self::Node(NodeOp::Make, name, case) => write!(out, "node.make[{name},{case}]"),
            Self::Node(NodeOp::Get(field), name, case) => {
                write!(out, "node.get[{name},{case},{field}]")
            }
            Self::Node(NodeOp::Put(field), name, case) => {
                write!(out, "node.put[{name},{case},{field}]")
            }
            Self::CaseOf(name) => write!(out, "node.case[{name}]"),
            Self::Int(_) | Self::Cmp(_) | Self::Bool(_) | Self::Text(_) | Self::Io(_) => {
                let plain = PLAIN_KEYS.iter().find(|(_, key)| key == self);
                out.write_str(plain.map_or("", |(spelling, _)| spelling))
            }
        }
    }
}

impl PrimKey {
    /// The spelling, or `None` for a key that is not what its spelling reads
    /// back as: the fields are public, so a caller can build `CaseOf("x y")`
    /// or a type nested too deep to render.
    fn spelling(&self) -> Option<String> {
        if let Self::Eq(data_type) | Self::Seq(_, data_type) = self
            && data_type.nesting() > MAX_TYPE_NESTING
        {
            return None;
        }
        let spelling = self.to_string();
        (Self::parse(&spelling).as_ref() == Some(self)).then_some(spelling)
    }

    /// The key `spelling` names, or `None` for any text that is not the one
    /// spelling of a key.
    pub fn parse(spelling: &str) -> Option<Self> {
        if let Some((_, key)) = PLAIN_KEYS.iter().find(|(plain, _)| *plain == spelling) {
            return Some(key.clone());
        }
        let (head, arguments) = spelling.split_once('[')?;
        let mut reader = KeyReader::new(arguments);
        let key = match head {
            "eq" => Self::Eq(reader.data_type()?),
            "node.case" => Self::CaseOf(reader.type_name()?),
            "node.make" => {
                let name = reader.type_name()?;
                Self::Node(NodeOp::Make, name, reader.number()?)
            }
            "node.get" | "node.put" => {
                let name = reader.type_name()?;
                let case = reader.number()?;
                let field = reader.number()?;
                let op = if head == "node.get" {
                    NodeOp::Get(field)
                } else {
                    NodeOp::Put(field)
                };
                Self::Node(op, name, case)
            }
            _ => {
                let (_, op) = SEQ_KEYS.iter().find(|(known, _)| *known == head)?;
                Self::Seq(*op, reader.data_type()?)
            }
        };
        (reader.rest == "]" && key.to_string() == spelling).then_some(key)
    }
}

/// Reads the arguments of a key from the text after its `[`, or a type from
/// the text of a word type.
struct KeyReader<'a> {
    rest: &'a str,
    /// The parentheses open at `rest`.
    depth: usize,
}

impl<'a> KeyReader<'a> {
    fn new(rest: &'a str) -> Self {
        Self { rest, depth: 0 }
    }

    /// Whether `text` is the canonical name of a declared type.
    fn is_type_name(text: &str) -> bool {
        let mut reader = KeyReader::new(text);
        reader.type_name().is_some() && reader.rest.is_empty()
    }

    fn open(&mut self) -> Option<()> {
        self.eat('(')?;
        self.depth += 1;
        (self.depth <= MAX_TYPE_NESTING).then_some(())
    }

    fn close(&mut self) -> Option<()> {
        self.depth -= 1;
        self.eat(')')
    }

    fn eat(&mut self, expected: char) -> Option<()> {
        self.rest = self.rest.strip_prefix(expected)?;
        Some(())
    }

    fn name(&mut self) -> Option<&'a str> {
        if !self.rest.starts_with(|c: char| c.is_ascii_alphabetic()) {
            return None;
        }
        let end = self
            .rest
            .find(|c: char| !(c.is_ascii_alphanumeric() || matches!(c, '-' | '?' | '!' | '.')))
            .unwrap_or(self.rest.len());
        let (name, rest) = self.rest.split_at(end);
        self.rest = rest;
        Some(name)
    }

    fn data_type(&mut self) -> Option<DataType> {
        if self.eat('@').is_some() {
            return self
                .type_name()
                .map(|name| DataType::Named(Arc::from(name)));
        }
        match self.name()? {
            "Int" => Some(DataType::Int),
            "Bool" => Some(DataType::Bool),
            "Unit" => Some(DataType::Unit),
            "Text" => Some(DataType::Text),
            "Seq" => {
                self.open()?;
                let element = self.data_type()?;
                self.close()?;
                Some(DataType::Seq(Arc::new(element)))
            }
            _ => None,
        }
    }

    /// The canonical name of a declared type, checked and kept as written.
    fn type_name(&mut self) -> Option<String> {
        let start = self.rest;
        if RESERVED_TYPE_NAMES.contains(&self.name()?) {
            return None;
        }
        if self.rest.starts_with('(') {
            self.open()?;
            self.data_type()?;
            while self.eat(',').is_some() {
                self.data_type()?;
            }
            self.close()?;
        }
        Some(String::from(&start[..start.len() - self.rest.len()]))
    }

    /// A number after a comma. `parse` refuses one not in its shortest form.
    fn number(&mut self) -> Option<u32> {
        self.eat(',')?;
        let end = self
            .rest
            .find(|c: char| !c.is_ascii_digit())
            .unwrap_or(self.rest.len());
        let (digits, rest) = self.rest.split_at(end);
        self.rest = rest;
        digits.parse().ok()
    }
}
