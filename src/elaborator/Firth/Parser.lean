import elaborator.Firth.TypeSyntax
import elaborator.Firth.Brackets
import elaborator.Firth.Types

namespace Firth.Elaborator

open Firth.Elaborator.StackEffect (AType)

/-- How to fix a `;` that ends a definition while a bracket is still open,
when the brackets after it close everything. -/
inductive EarlyEndFix where
  /-- A later `;` ends the word, so this one is extra. -/
  | delete
  /-- Nothing follows the closing bracket before the next declaration or the
  end of the input, so this `;` belongs just after it. -/
  | move
  /-- The body goes on after the closing bracket with no `;` to end it. -/
  | endAfterBody
  deriving Repr, BEq

inductive ParseCause where
  | lexical | grammar | delimiter | validation
  deriving Repr, BEq

/-- A word's opening `locals` block that binds its inputs out of order, and
the block to write instead. -/
structure LocalsBlock where
  word : String
  /-- Each name of the block, the stack-effect input it binds and that
  input's type, in the block's order. -/
  pairs : List (String × String × AType)
  /-- The block to write: every input from the deepest one the old block
  names up to the top, named as `locals` can bind them. -/
  block : List String
  /-- Names in the old block that claim no input by their label, each with
  the name in the new block the body should write instead. -/
  renames : List (String × String) := []
  /-- The names the body should push first, bottom to top, in place of the
  values the old block left on the stack. -/
  prelude : List String := []
  /-- Whether an inner `locals` block binds a name to rename again, so that
  the name means two things in the body and no edit can be stated by name. -/
  rebound : Bool := false
  /-- Whether the word, edited as above, was checked and is accepted. When
  it is not, the diagnostic states no edit. -/
  checked : Bool := false
  /-- Whether the check of the word, edited or as written, stopped at its limit,
  so that nothing is known of the edit. -/
  undecided : Bool := false
  /-- The words whose declared effects checking the edit read: those the
  word, as written and as edited, calls before its check stops. -/
  consulted : List String := []
  deriving Repr, BEq

structure ParseError where
  code : String
  primary : Span
  expected : Option String := none
  actual : Option String := none
  cause : ParseCause := .grammar
  /-- For `firth.name.unresolved` when the name is one the enclosing word's
  stack effect declares: that effect's input and output names, in order, so
  the diagnostic can say that stack-effect names are not variables and show
  the `locals` block that binds the inputs. Empty otherwise. -/
  effectInputs : List String := []
  effectOutputs : List String := []
  /-- For `firth.name.locals-order`: every word whose opening `locals` block
  binds its inputs out of order. Empty otherwise. -/
  localsBlocks : List LocalsBlock := []
  /-- For `firth.syntax.unnamed-stack-item`: the type written with no name. -/
  unnamedType : Option TypeTree := none
  /-- For `firth.syntax.definition-ended-early`: when the text after the
  `;` closes every bracket still open before any other `;`, the text and
  span of the bracket that closes the outermost one, and how to fix the
  `;`. -/
  closedBy : Option (String × Span × EarlyEndFix) := none
  /-- For the errors of a program of several files (`dec.multi-file-imports`):
  the other files the error is about, as source paths. The file that
  defines a name for `firth.name.not-exported` and
  `firth.name.duplicate-canonical`, the refused file for
  `firth.name.import-failed`, the files around the cycle, starting and
  ending with this one, for `firth.name.import-cycle`, the `std:` path of the
  file for `firth.name.import-library`, the path looked for in
  `firth.name.import-not-found`, and after it, or alone in
  `firth.name.import-path`, the standard library's files when the import was
  written with `std:`. Empty otherwise. -/
  files : List String := []
  /-- Names the report lists: the cases a `match` leaves out, or the fields
  or cases a type has where the source names another. Empty otherwise. -/
  listed : List String := []
  /-- For a match with an arm for one case, alone or beside one for all the
  others: the operation that asks for that case, `V.is-c`. -/
  onlyCase : Option String := none
  /-- For `firth.name.not-exported`: the words and types that file does
  export, by canonical key. Empty otherwise. -/
  exports : List String := []
  /-- For a syntax error at a bracket that closes another than the innermost
  one, or at the end of a word with a bracket open: which are open, and the
  likely repair (`Brackets.lean`). -/
  brackets : Option Brackets.Report := none
  /-- For an error in the body of a word: the word. -/
  word : Option String := none
  deriving Repr, BEq

structure Located (α : Type) where
  span : Span
  value : α
  deriving Repr, BEq

inductive Literal where
  | integer (value : Int)
  | boolean (value : Bool)
  /-- `unit`: the one value of `Unit`. -/
  | unit
  | character (value : Char)
  | string (value : String)
  /-- `{ 1 2 3 }`: a sequence of values of one type, which may be sequences. -/
  | sequence (element : Firth.Interpreter.DataType) (values : List Firth.Interpreter.Literal)
  deriving Repr, BEq

structure LocatedName where
  name : String
  span : Span
  deriving Repr, BEq

inductive StackItem where
  | row (name : String) (span : Span)
  | value (name : String) (type : TypeExpr) (span : Span)
  deriving Repr, BEq

structure StackEffect where
  rowBinders : List LocatedName
  /-- The type variables the effect binds, after its rows or among them
  (`dec.generic-words`). -/
  typeBinders : List LocatedName := []
  rows : List String
  input : List StackItem
  output : List StackItem
  span : Span
  /-- The rows the parser gave to outputs that are quotations and name no
  row, one each: bound like `rowBinders`, and not written
  (`dec.quotation-parameter-rows`). -/
  implicitRows : List String := []
  deriving Repr, BEq

/-- The row a side of a stack effect starts with. -/
def rowOfItems : List StackItem → Option String
  | .row name _ :: _ => some name
  | _ => none

/-- An arm of a match: its case, its body with the span of the body's
brackets, and the span of the whole arm. `binder` is the span of the braces
in `c { x } [ body ]`, whose body is `locals { x } { body }`. -/
structure MatchArm (β : Type) where
  caseName : LocatedName
  binder : Option Span := none
  body : β
  bodySpan : Span
  span : Span
  deriving Repr, BEq

inductive Item where
  | literal (literal : Located Literal) (span : Span)
  | word (name : String) (span : Span)
  | atom (name : String) (span : Span)
  | primitive (name : String) (span : Span)
  | quotation (items : List Item) (span : Span)
  | locals (names : List LocatedName) (items : List Item) (span : Span)
  /-- `V match { c [ body ] ... }`. Name resolution makes it the kernel's
  `if`s (`Declarations.lean`), so nothing after that meets one. `keyword`
  runs from the type's name to `match`. -/
  | matchOn (type : LocatedName) (arms : List (MatchArm (List Item)))
      (keyword span : Span)
  deriving Repr, BEq, Nonempty

structure UseDecl where
  name : String
  alias : Option String
  span : Span
  deriving Repr, BEq

/-- `import "path";`: another source file of the program, by a path relative
to the importing file's directory (`dec.multi-file-imports`). -/
structure ImportDecl where
  path : String
  span : Span
  deriving Repr, BEq

/-- A `match` in a body that has been written as `if`s: its type, where
`V match` is written, and each arm's case and place, in the order the type
declares its cases. `bodies` are what the arms run on the matched value, in
the same order. For reports. -/
structure MatchInfo where
  type : String
  keyword : Span
  span : Span
  arms : List (String × Span)
  bodies : List (List Item) := []
  /-- Each arm's body, brackets included. -/
  bodySpans : List Span := []
  deriving Repr, BEq

/-- A word whose body did not parse. -/
structure BrokenWord where
  /-- Its canonical key. -/
  name : String
  /-- Its first error. -/
  error : ParseError
  /-- The tokens of its body: up to its `;`, or up to the error when it is not
  certain where the body ends. -/
  body : List Token
  deriving Repr, BEq

structure WordDefinition where
  name : String
  effect : StackEffect
  body : List Item
  span : Span
  /-- The matches of the body, once name resolution has written them out. -/
  matches_ : List MatchInfo := []
  /-- Whether its body did not parse, and is left empty here. -/
  broken : Bool := false
  deriving Repr, BEq

inductive TypeKind where
  | record | variant
  deriving Repr, BEq

/-- How the source writes a kind of type. -/
def TypeKind.keyword : TypeKind → String
  | .record => "record"
  | .variant => "variant"

/-- A field of a record, which always has a type, or a case of a variant,
which has one when it has a payload. -/
structure MemberDecl where
  name : LocatedName
  type : Option TypeExpr
  deriving Repr, BEq

/-- `record Name A B { f:Type ... }` or `variant Name A { c:Type d ... }`
(`dec.typed-records-and-variants`). -/
structure TypeDecl where
  kind : TypeKind
  name : LocatedName
  params : List LocatedName
  members : List MemberDecl
  span : Span
  deriving Repr, BEq

inductive Declaration where
  | «import» (decl : ImportDecl)
  /-- `export a b;`: words this file offers to the files that import it. -/
  | «export» (names : List LocatedName) (span : Span)
  | use (decl : UseDecl)
  | word (decl : WordDefinition)
  | type (decl : TypeDecl)
  | vocabulary (name : String) (declarations : List Declaration) (span : Span)
  deriving Repr, BEq

structure SourceFile where
  declarations : List Declaration
  span : Span
  deriving Repr, BEq

inductive ParseOutput where
  | success (file : SourceFile)
  | failure (errors : List ParseError)
  deriving Repr, BEq

private structure LexState where
  chars : List Char
  position : Position

private structure LexResult where
  tokens : List Token
  endPosition : Position
  deriving Nonempty

private def advance (p : Position) (c : Char) : Position :=
  let byteWidth := (String.singleton c).toUTF8.size
  if c = '\n' then { offset := p.offset + byteWidth, line := p.line + 1, column := 1 }
  else { offset := p.offset + byteWidth, line := p.line, column := p.column + 1 }

private def mkSpan (a b : Position) : Span := { start := a, stop := b }
private def startPos : Position := { offset := 0, line := 1, column := 1 }
private def eofSpan (p : Position) : Span := mkSpan p p
private instance : Inhabited Position := ⟨startPos⟩
private instance : Inhabited Span := ⟨eofSpan startPos⟩
private instance : Inhabited Token := ⟨{ kind := .symbol "", span := eofSpan startPos }⟩

private def err (code : String) (s : Span) (cause := ParseCause.grammar)
    (expected actual : Option String := none) : ParseError :=
  { code, primary := s, expected, actual, cause }

private def charsToString (cs : List Char) : String := String.ofList cs.reverse
private def isAsciiLetter (c : Char) : Bool :=
  ('a' <= c && c <= 'z') || ('A' <= c && c <= 'Z')
private def isLetter (c : Char) : Bool := isAsciiLetter c
private def isDigit (c : Char) : Bool := '0' <= c && c <= '9'
private def isNameChar (c : Char) : Bool :=
  isAsciiLetter c || c = 'ρ' || c = 'π' || isDigit c || c = '-' || c = '?' || c = '!' || c = '.'
private def isWordName (s : String) : Bool :=
  let cs := s.toList
  match cs with
  | [] => false
  | c :: rest => isLetter c && rest.all (fun x => isLetter x || isDigit x || x = '-' || x = '?' || x = '!')
private def isRowName (s : String) : Bool :=
  match s.toList with
  | 'ρ' :: rest => rest.all (fun c => isAsciiLetter c || isDigit c || c = '-')
  | _ => false
private def reserved (s : String) : Bool :=
  ["true", "false", "unit", "many", "linear", "forall", "vocab", "use", "as", "import", "export", "locals", "prim",
   "dup", "drop", "swap", "pick", "roll", "dip", "call", "compose", "quote", "if"].contains s
/-- Whether `name` is a word of the language, which no definition can have. -/
def reservedWord (name : String) : Bool := reserved name
private def validWordName (s : String) : Bool := isWordName s && !reserved s

/-- Whether `s` is a name with the names it is in before it. The last may be a
word of the language after a type's name, as in `Answer.true`: no type has that
operation, and the declaration, which may come later, is what is reported. -/
private def validQualifiedName (s : String) : Bool :=
  match (s.splitOn ".").reverse with
  | last :: type :: scopes => (validWordName last || (reserved last && type.front.isUpper)) && (type :: scopes).all validWordName
  | parts => parts.all validWordName

private partial def readWhile (pred : Char → Bool) (st : LexState) (acc : List Char) : List Char × LexState :=
  match st.chars with
  | c :: rest => if pred c then readWhile pred { chars := rest, position := advance st.position c } (c :: acc) else (acc, st)
  | [] => (acc, st)

private partial def readString (opening : Position) (st : LexState) (acc : List Char) : Except ParseError (String × LexState) :=
  match st.chars with
  | [] => .error (err "firth.syntax.unterminated-string" (mkSpan opening st.position) .delimiter)
  | '"' :: rest => .ok (charsToString acc, { chars := rest, position := advance st.position '"' })
  | '\\' :: rest =>
      match rest with
      | [] => .error (err "firth.syntax.unterminated-string" (mkSpan opening (advance st.position '\\')) .delimiter)
      | c :: more =>
          if !['\\', '"', 'n', 'r', 't'].contains c then
            .error (err "firth.syntax.invalid-escape" (mkSpan st.position (advance (advance st.position '\\') c)) .validation)
          else
            let value := match c with | '\\' => '\\' | '"' => '"' | 'n' => '\n' | 'r' => '\r' | 't' => '\t' | _ => c
            readString opening { chars := more, position := advance (advance st.position '\\') c } (value :: acc)
  | c :: rest =>
      if c = '\n' || c = '\r' || c.toNat < 32 || (c.toNat >= 127 && c.toNat <= 159) then
        .error (err "firth.syntax.invalid-character" (mkSpan st.position (advance st.position c)) .validation)
      else readString opening { chars := rest, position := advance st.position c } (c :: acc)

private partial def literalStop (p : Position) : List Char → Position
  | [] => p
  | '\'' :: _ => advance p '\''
  | c :: rest => literalStop (advance p c) rest

private def readChar (opening : Position) (st : LexState) : Except ParseError (Char × LexState) :=
  match st.chars with
  | '\\' :: '\'' :: rest =>
      .ok ('\\', { chars := rest, position := advance (advance st.position '\\') '\'' })
  | '\\' :: c :: '\'' :: _ =>
      .error (err "firth.syntax.invalid-escape"
        (mkSpan opening (advance (advance (advance st.position '\\') c) '\'')) .validation)
  | '\\' :: c :: rest =>
      .error (err "firth.syntax.invalid-escape"
        (mkSpan opening (literalStop st.position ('\\' :: c :: rest))) .validation)
  | c :: '\'' :: rest =>
      if c = '\n' || c = '\r' || c.toNat < 32 || (c.toNat >= 127 && c.toNat <= 159) then
        .error (err "firth.syntax.invalid-character"
          (mkSpan opening (advance (advance st.position c) '\'')) .validation)
      else .ok (c, { chars := rest, position := advance (advance st.position c) '\'' })
  | c :: d :: '\'' :: _ =>
      .error (err "firth.syntax.overlong-character"
        (mkSpan opening (literalStop st.position (c :: d :: '\'' :: []))) .validation)
  | c :: d :: rest =>
      .error (err "firth.syntax.overlong-character"
        (mkSpan opening (literalStop st.position (c :: d :: rest))) .validation)
  | _ =>
      let stop := if st.chars.isEmpty then advance opening '\'' else literalStop st.position st.chars
      .error (err "firth.syntax.unterminated-character" (mkSpan opening stop) .delimiter)

private def lexCharacter (st : LexState) (rest : List Char) : Except ParseError (Token × LexState) :=
  match readChar st.position { chars := rest, position := advance st.position '\'' } with
  | .error e => .error e
  | .ok (v, next) => .ok ({ kind := .character v, span := mkSpan st.position next.position }, next)

private partial def lex (st : LexState) (acc : List Token) : Except (ParseError × List Token) LexResult :=
  match st.chars with
  | [] => .ok { tokens := acc.reverse, endPosition := st.position }
  | c :: rest =>
      if " \t\n\r".contains c then lex { chars := rest, position := advance st.position c } acc
      else if c = '\\' then
        let (_, after) := readWhile (· ≠ '\n') { chars := rest, position := advance st.position c } []
        lex after acc
      else if c = '(' && rest.head? = some '*' then
        let rec block (xs : List Char) (p : Position) : Except ParseError LexState :=
          match xs with
          | [] => .error (err "firth.syntax.unterminated-comment" (mkSpan st.position p) .delimiter)
          | '*' :: ')' :: tail => .ok { chars := tail, position := advance (advance p '*') ')' }
          | x :: tail => block tail (advance p x)
        match rest with
        | _ :: tail => match block tail (advance (advance st.position '(') '*') with | .error e => .error (e, acc) | .ok next => lex next acc
        | [] => .error (err "firth.syntax.unterminated-comment"
            (mkSpan st.position (advance (advance st.position '(') '*')) .delimiter, acc)
      else if c = '"' then
        match readString st.position { chars := rest, position := advance st.position c } [] with
        | .error e => .error (e, acc)
        | .ok (v, next) => lex next ({ kind := .string v, span := mkSpan st.position next.position } :: acc)
      else if c = '\'' then
        match lexCharacter st rest, acc with
        | .ok (token, next), _ => lex next (token :: acc)
        -- A `'` touching the name before it, with no closing `'` before the
        -- next space, as in `q':Int`, was meant as part of that name. A closed
        -- literal such as `dup'ab'` keeps the literal's own error.
        | .error e, { kind := .identifier name, span } :: _ =>
            if span.stop == st.position && !(rest.takeWhile (fun x => !" \t\n\r".contains x)).contains '\'' then
              .error (err "firth.syntax.quote-in-name" (mkSpan span.start (advance st.position c))
                .lexical none (some (name ++ "'")), acc)
            else .error (e, acc)
        | .error e, _ => .error (e, acc)
      else if isDigit c || (c = '-' && rest.head?.any isDigit) then
        let (cs, next) := readWhile isDigit { chars := if c = '-' then rest else c :: rest, position := if c = '-' then advance st.position c else st.position } []
        let text := (if c = '-' then "-" else "") ++ charsToString cs
        lex next ({ kind := .integer text, span := mkSpan st.position next.position } :: acc)
      else if isAsciiLetter c || c = 'ρ' || c = 'π' then
        let (cs, next) := readWhile isNameChar st []
        -- A `_` touching the name, as in `white_took`, was meant as part of
        -- it, so the whole run of name characters and underscores is one
        -- identifier here. `parse` reports it (`underscoreError`) unless an
        -- error comes before it.
        if next.chars.head? == some '_' then
          let (whole, after) := readWhile (fun x => isNameChar x || x = '_') st []
          lex after ({ kind := .identifier (charsToString whole), span := mkSpan st.position after.position } :: acc)
        else
        lex next ({ kind := .identifier (charsToString cs), span := mkSpan st.position next.position } :: acc)
      -- A name that starts with `_`, as in `_helper`, is kept whole the same
      -- way. A `_` with no letter after it is still the symbol.
      else if c = '_' && (rest.dropWhile (· = '_')).head?.any isAsciiLetter then
        let (whole, after) := readWhile (fun x => isNameChar x || x = '_') st []
        lex after ({ kind := .identifier (charsToString whole), span := mkSpan st.position after.position } :: acc)
      else if c = '-' && rest.head? = some '-' then
        lex { chars := rest.drop 1, position := advance (advance st.position '-') '-' }
          ({ kind := .symbol "--", span := mkSpan st.position (advance (advance st.position '-') '-') } :: acc)
      else if "{}[]();,:^+-*/%=<>_&|~".contains c then
        let next := { chars := rest, position := advance st.position c }
        lex next ({ kind := .symbol (String.singleton c), span := mkSpan st.position next.position } :: acc)
      else .error (err "firth.syntax.invalid-token" (mkSpan st.position (advance st.position c)) .lexical, acc)

private structure Parser where
  tokens : Array Token
  index : Nat
  eofPosition : Position
  /-- The bracket that closes the tokens, when they are the inside of one
  (a stack effect's `)`): running out of tokens is meeting it, not the end of
  the input. -/
  closing : Option Token := none
  /-- Set only for the parse of the tokens before a lexical error (see
  `parse`): the end of these tokens is a cut, not the end of the source. -/
  lexicalCut : Bool := false
  deriving Nonempty

private def current (p : Parser) : Option Token := p.tokens[p.index]?
private def remaining (p : Parser) : Nat := p.tokens.size - p.index
private def lastStop (p : Parser) (fallback : Position) : Position :=
  ((p.tokens[p.index - 1]?).map (·.span.stop)).getD fallback
private def bump (p : Parser) : Parser := { p with index := p.index + 1 }
private def kindText : TokenKind → String
  | .identifier s | .integer s | .symbol s => s
  | .character _ => "character"
  | .string _ => "string"
private def isSymbol (s : String) (t : Token) : Bool := t.kind == .symbol s
private def expected {α : Type} (p : Parser) (what : String) : Except ParseError α :=
  match current p with
  | some t => .error (err "firth.syntax.unexpected-token" t.span .grammar (some what) (some (kindText t.kind)))
  | none => match p.closing with
    | some t => .error (err "firth.syntax.unexpected-token" t.span .grammar (some what) (some (kindText t.kind)))
    | none => .error (err "firth.syntax.unexpected-eof" (eofSpan p.eofPosition) .delimiter (some what) none)
private def takeSymbol (p : Parser) (s : String) : Except ParseError Parser :=
  match current p with | some t => if isSymbol s t then .ok (bump p) else expected p s | none => expected p s
private def takeIdent (p : Parser) : Except ParseError (String × Span × Parser) :=
  match current p with
  | some t => match t.kind with | .identifier s => .ok (s, t.span, bump p) | _ => .error (err "firth.syntax.expected-name" t.span .grammar (some "name") (some (kindText t.kind)))
  | none => expected p "name"
private def literalOf : TokenKind → Option Literal
  | .integer s => s.toInt?.map .integer
  | .string s => some (.string s)
  | .character c => some (.character c)
  | .identifier "true" => some (.boolean true)
  | .identifier "false" => some (.boolean false)
  | .identifier "unit" => some .unit
  | _ => none

/-- The value of a literal in the kernel: a text is its UTF-8 bytes, and a
character the `Int` of its code point (`spec/surface/syntax.md`). -/
def dataLiteral : Literal → Option Firth.Interpreter.Literal
  | .integer value => some (.int value)
  | .boolean value => some (.bool value)
  | .unit => some .unit
  | .string value => some (.text value.toUTF8.data.toList)
  | .character value => some (.int value.toNat)
  | .sequence element values => some (.seq element values)

/-- How deep a sequence literal may nest: as deep as a type may
(`maxTypeNesting`), which the kernel's primitives at that type take. -/
def maxSequenceNesting : Nat := 32

private def parsePrimitiveName (p : Parser) : Except ParseError (String × Span × Parser) :=
  match current p with
  | some t =>
      match t.kind with
      | .identifier s =>
          if validQualifiedName s || s == "π" then .ok (s, t.span, bump p)
          else .error (err "firth.syntax.invalid-name" t.span .validation (some "primitive name") (some s))
      | .symbol s =>
          if s ∈ ["+", "-", "*", "/", "%", "=", "<", ">", "_", "&", "|", "~"] then
            -- `<` or `>` directly followed by `=` is one name, the
            -- primitives `prim <=` and `prim >=`; `prim < =` is two items.
            match current (bump p) with
            | some next =>
                if (s == "<" || s == ">") && isSymbol "=" next &&
                    next.span.start.offset == t.span.stop.offset then
                  .ok (s ++ "=", mkSpan t.span.start next.span.stop, bump (bump p))
                else .ok (s, t.span, bump p)
            | none => .ok (s, t.span, bump p)
          else .error (err "firth.syntax.invalid-name" t.span .validation (some "primitive name") (some s))
      | _ => .error (err "firth.syntax.expected-name" t.span .grammar (some "primitive name") (some (kindText t.kind)))
  | none => expected p "primitive name"

private def parseName (p : Parser) (qualified : Bool) : Except ParseError (String × Span × Parser) :=
  match takeIdent p with
  | .error e => .error e
  | .ok (n, s, q) =>
      if (if qualified then validQualifiedName n else validWordName n) then .ok (n, s, q)
      else .error (err "firth.syntax.invalid-name" s .validation (some (if qualified then "qualified name" else "word name")) (some n))

private def parseRefinement (p : Parser) (opening : Token) : Except ParseError (Refinement × Parser) :=
  let rec go (fuel : Nat) (q : Parser) (acc : List TokenKind) : Except ParseError (List TokenKind × Parser × Position) :=
    if fuel = 0 then .error (err "firth.syntax.unterminated-refinement" (eofSpan opening.span.stop) .delimiter (some "}") none) else
    match current q with
    | none => .error (err "firth.syntax.unterminated-refinement" (mkSpan opening.span.start opening.span.stop) .delimiter (some "}") none)
    | some t => if isSymbol "}" t then
        if acc.isEmpty then .error (err "firth.syntax.empty-refinement" t.span .validation)
        else .ok (acc.reverse, bump q, t.span.stop)
      else if isSymbol "{" t then .error (err "firth.syntax.invalid-refinement" t.span .validation)
      else go (fuel - 1) (bump q) (t.kind :: acc)
  match go (remaining p + 1) (bump p) [] with
  | .error e => .error e
  | .ok (tokens, q, stop) =>
      let rec badCommas (seenToken afterComma : Bool) : List TokenKind → Bool
        | [] => afterComma
        | x :: rest => if x == TokenKind.symbol "," then !seenToken || afterComma || badCommas true true rest else badCommas true false rest
      let badComma := badCommas false false tokens
      if badComma then .error (err "firth.syntax.invalid-refinement" (eofSpan stop) .validation)
      else .ok ({ span := mkSpan opening.span.start stop, tokens }, q)

/-- The types that take no arguments; a type variable takes none either. A capitalised name after one of them
is the next stack item, so `( a:Int Bool -- )` is still an unnamed `Bool`. -/
private def nullaryTypes : List String :=
  ["Int", "Bool", "Unit", "Text", "World"]

/-- Whether `name` is capitalised as a type's name is, in its last part when
it is qualified: `Item`, `inv.Item`. -/
private def capitalised (name : String) : Bool :=
  ((name.splitOn ".").getLastD name).front.isUpper

/-- Whether the token at `p` starts a type argument: a `(`, a `[`, which
starts a quotation type, or a capitalised name not followed by `:`, which would make it the next item's label. Any
capitalised name is read as an argument, so that `Seq Foo` is refused as a
type rather than as stray text. -/
private def startsTypeArgument (p : Parser) : Bool :=
  match current p with
  | some t => match t.kind with
    | .identifier name => capitalised name && !(current (bump p)).any (isSymbol ":")
    | .symbol "(" | .symbol "[" => true
    | _ => false
  | none => false

/-- Whether the `[` at `p` is closed with no `--` of its own inside, so that
it starts no quotation type: `Option[Int]`. -/
private def bracketedArguments (p : Parser) : Bool :=
  let rec go (fuel depth : Nat) (p : Parser) : Bool := match fuel, current p with
    | fuel + 1, some t =>
        if isSymbol "[" t then go fuel (depth + 1) (bump p)
        else if isSymbol "--" t && depth == 1 then false
        else if isSymbol "]" t then depth == 1 || go fuel (depth - 1) (bump p)
        else go fuel depth (bump p)
    | _, _ => false
  (current p).any (isSymbol "[") && go (remaining p + 1) 0 p

/-- The type variable a type is, when it is one and nothing else. -/
private def bareVariable : TypeTree → Option (String × Span)
  | .name written span => if isTypeVariable written then some (written, span) else none
  | _ => none

/-- A type written with no label, and the item to write instead. -/
private def unnamedType (tree : TypeTree) : ParseError :=
  { err "firth.syntax.unnamed-stack-item" tree.span .validation
      (some s!"name:{tree.render}") (some tree.render) with unnamedType := some tree }

mutual
  /-- A type whose head `head`, at `headSpan`, has been read: the head and
  the arguments after it, if it takes any. -/
  private partial def parseTypeApp (bound : List String) (head : String) (headSpan : Span)
      (p : Parser) : Except ParseError (TypeTree × Parser) :=
    parseTypeArgs bound head p [] >>= fun (args, q) =>
      if args.isEmpty then .ok (.name head headSpan, q)
      else .ok (.app head headSpan args (mkSpan headSpan.start (lastStop q headSpan.stop)), q)

  /-- The arguments of `head`, as long as the next token starts one. -/
  private partial def parseTypeArgs (bound : List String) (head : String) (p : Parser)
      (acc : List TypeTree) : Except ParseError (List TypeTree × Parser) :=
    if nullaryTypes.contains head || isTypeVariable head || !startsTypeArgument p then .ok (acc.reverse, p)
    else if let (true, some bracket) := (bracketedArguments p, current p) then
      .error (err "firth.syntax.expected-name" bracket.span .grammar (some "type argument") (some "["))
    else parseTypeArg bound p >>= fun (arg, q) => parseTypeArgs bound head q (arg :: acc)

  /-- One argument: a name, a quotation type, or a type in parentheses,
  which may have arguments of its own. A usage belongs to the whole stack item, so a `^`
  inside the parentheses is refused. -/
  private partial def parseTypeArg (bound : List String) (p : Parser) : Except ParseError (TypeTree × Parser) :=
    match current p with
    | some { kind := .identifier name, span } => .ok (.name name span, bump p)
    | some { kind := .symbol "(", .. } =>
        parseWholeType bound (bump p) >>= fun (tree, r) =>
            match current r with
            | some caret =>
                if isSymbol "^" caret then
                  let (text, stop) := match current (bump r) with
                    | some { kind := .identifier usage, span } => ("^" ++ usage, span.stop)
                    | _ => ("^", caret.span.stop)
                  .error (err "firth.syntax.usage-in-type-argument" (mkSpan caret.span.start stop)
                    .validation none (some text))
                else takeSymbol r ")" |>.map (tree, ·)
            | none => takeSymbol r ")" |>.map (tree, ·)
    | some token =>
        if isSymbol "[" token then parseQuotationType bound token (bump p) else expected p "type"
    | _ => expected p "type"

  /-- A whole type, with no usage: a quotation type, or a head and its
  arguments. -/
  private partial def parseWholeType (bound : List String) (p : Parser) :
      Except ParseError (TypeTree × Parser) :=
    match current p with
    | some token =>
        if isSymbol "[" token then parseQuotationType bound token (bump p)
        else parseName p true >>= fun (head, headSpan, q) => parseTypeApp bound head headSpan q
    | none => parseName p true >>= fun (head, headSpan, q) => parseTypeApp bound head headSpan q

  /-- A quotation type after its `[`: what the quotation takes, `--`, what
  it leaves, and `]`. A row comes first on its side, and is on both sides or
  on neither. -/
  private partial def parseQuotationType (bound : List String) (opening : Token) (p : Parser) :
      Except ParseError (TypeTree × Parser) :=
    parseTypeItems bound opening "--" p [] >>= fun (input, q) =>
      parseTypeItems bound opening "]" q [] >>= fun (output, r) =>
        let span := mkSpan opening.span.start (lastStop r opening.span.stop)
        match TypeTree.rowOf input, TypeTree.rowOf output with
        | some (row, _), none | none, some (row, _) =>
            .error (err "firth.syntax.one-sided-quotation-row" span .validation none (some row))
        | _, _ => .ok (.quotation input output span, r)

  /-- The items of one side of a quotation type, up to `close`. -/
  private partial def parseTypeItems (bound : List String) (opening : Token) (close : String)
      (p : Parser) (acc : List TypeItem) : Except ParseError (List TypeItem × Parser) :=
    let unterminated : Except ParseError (List TypeItem × Parser) :=
      .error (err "firth.syntax.unterminated-quotation-type" opening.span .delimiter (some close))
    match current p with
    | none => unterminated
    | some token =>
        if isSymbol close token then .ok (acc.reverse, bump p)
        else if isSymbol "--" token || isSymbol "]" token then unterminated
        else match token.kind with
          | .identifier name =>
              if isRowName name then
                if !bound.contains name then
                  .error (err "firth.syntax.unbound-row" token.span .validation (some "bound row") (some name))
                else if !acc.isEmpty then
                  .error (err "firth.syntax.misplaced-quotation-row" token.span .validation none (some name))
                else parseTypeItems bound opening close (bump p) [.row name token.span true]
              else parseLabel p >>= fun (label, labelSpan, q) =>
                parseWholeType bound q >>= fun (type, r) =>
                  parseUsage type r type.span.stop >>= fun (usage, s, stop) =>
                    match current s with
                    | some brace =>
                        if isSymbol "{" brace then
                          .error (err "firth.syntax.refinement-in-quotation-type" brace.span .validation)
                        else parseTypeItems bound opening close s
                          (.value label type usage (mkSpan labelSpan.start stop) :: acc)
                    | none => unterminated
          | _ => if isSymbol "[" token then
              unnamedQuotationType bound token p >>= fun _ => expected p "name"
            else expected p "name"

  /-- The label of an item and its `:`. A type written with no label is
  reported as one, `Seq` with its element type. -/
  private partial def parseLabel (p : Parser) : Except ParseError (String × Span × Parser) :=
    takeIdent p >>= fun (name, span, q) =>
      if !validWordName name then
        .error (err "firth.syntax.invalid-stack-name" span .validation (some "stack item") (some name))
      else match takeSymbol q ":" with
        | .ok after => .ok (name, span, after)
        | .error e =>
            if ["Int", "Bool", "Unit", "Seq", "Text", "World"].contains name || isTypeVariable name then
              let tree : TypeTree := match name, current q with
                | "Seq", some t => match t.kind with
                  | .identifier elem =>
                      if (current (bump q)).any (isSymbol ":") then .name name span
                      else .app name span [.name elem t.span] (mkSpan span.start t.span.stop)
                  | _ => .name name span
                | _, _ => .name name span
              .error (unnamedType tree)
            else .error e

  /-- A quotation type where an item's label belongs, as in
  `( [ x:Int -- ] -- )`. -/
  private partial def unnamedQuotationType (bound : List String) (opening : Token)
      (p : Parser) : Except ParseError Unit :=
    parseQuotationType bound opening (bump p) >>= fun (tree, _) => .error (unnamedType tree)

  /-- The usage at `q`, if one is written, after the type `tree`, which ends
  at `stop`, and where the usage ends. A type variable takes none: the type
  it stands for has one. -/
  private partial def parseUsage (tree : TypeTree) (q : Parser) (stop : Position) :
      Except ParseError (Usage × Parser × Position) :=
    match current q with
    | some caret => if isSymbol "^" caret then
        if let some (written, at_) := bareVariable tree then
          let stop := ((current (bump q)).map (·.span.stop)).getD caret.span.stop
          .error (err "firth.syntax.usage-on-type-variable" (mkSpan at_.start stop) .validation none (some written))
        else
        match current (bump q) with
        | some t => match t.kind with
          | .identifier "many" => .ok (.many, bump (bump q), t.span.stop)
          | .identifier "linear" => .ok (.linear, bump (bump q), t.span.stop)
          | _ => .error (err "firth.syntax.invalid-usage" t.span .validation (some "many or linear") (some (kindText t.kind)))
        | none => expected (bump q) "many or linear"
      else .ok (.many, q, stop)
    | none => .ok (.many, q, stop)
end

/-- The type of a stack item, after its `:`: the type, read as a tree, then
its usage and refinement, which apply to the whole type. -/
private def parseType (bound : List String) (p₀ : Parser) : Except ParseError (TypeExpr × Parser) :=
  match parseWholeType bound p₀ with
  | .error e => .error e
  | .ok (tree, p) =>
  let nameSpan := tree.span
  match parseUsage tree p nameSpan.stop with
  | .error e => .error e
  | .ok (usage, q, usageStop) =>
      match current q with
      | some opening => if isSymbol "{" opening then
          match parseRefinement q opening with
          | .error e => .error e
          | .ok (refinement, after) =>
              if (current after).any (isSymbol "{") then
                .error (err "firth.syntax.multiple-refinements" (current after |>.get!).span .validation)
              else .ok ({ tree, usage, refinements := [refinement], span := mkSpan nameSpan.start refinement.span.stop }, after)
        else .ok ({ tree, usage, refinements := [], span := mkSpan nameSpan.start usageStop }, q)
      | none => .ok ({ tree, usage, refinements := [], span := mkSpan nameSpan.start usageStop }, q)

private def parseStackItem (p : Parser) (bound : List String) : Except ParseError (StackItem × Parser) :=
  match current p with
  | some { kind := .symbol "[", span } =>
      unnamedQuotationType bound { kind := .symbol "[", span } p >>= fun _ => expected p "name"
  | _ =>
  match takeIdent p with
  | .error e => .error e
  | .ok (n, ns, q) =>
      if isRowName n then
        if bound.contains n then .ok ((.row n ns), q)
        else .error (err "firth.syntax.unbound-row" ns .validation (some "bound row") (some n))
      else parseLabel p >>= fun (label, labelSpan, afterColon) =>
        parseType bound afterColon |>.map fun (type, r) =>
          (.value label type (mkSpan labelSpan.start type.span.stop), r)

/-- `effect` with a row in every quotation type that names none
(`dec.quotation-parameter-rows`): in an input the word's row, and in an
output a row of its own, bound at the word. With no input row, the word runs
on the whole stack and so does a quotation it takes. -/
private def fillQuotationRows (effect : StackEffect) : StackEffect :=
  let wordRow := rowOfItems effect.input
  let bound := effect.rowBinders.map (·.name)
  let isQuotationWithoutRow : TypeTree → Bool
    | .quotation input _ _ => (TypeTree.rowOf input).isNone
    | _ => false
  let fresh (used : List String) : String :=
    let candidates := (List.range (used.length + 1)).map fun index => s!"ρ{index + 1}"
    (candidates.find? (!used.contains ·)).getD "ρ"
  let fill (row : Option String) : StackItem → StackItem
    | .value name type span => .value name { type with tree := type.tree.withRow row } span
    | item => item
  let (output, implicitRows) := effect.output.foldl (init := (([] : List StackItem), ([] : List String)))
    fun (items, rows) item => match item with
      | .value _ type _ =>
          if isQuotationWithoutRow type.tree then
            let row := fresh (bound ++ rows)
            (items ++ [fill (some row) item], rows ++ [row])
          else (items ++ [fill none item], rows)
      | item => (items ++ [item], rows)
  { effect with input := effect.input.map (fill wordRow), output, implicitRows }

/-- A quotation type in an input that names no row, where the word binds two
or more: it would run on the word's own row, and the author may have meant
another. -/
private def ambiguousRow (effect : StackEffect) : Option ParseError :=
  if effect.rowBinders.length < 2 then none else
  effect.input.findSome? fun
    | .value name { tree := .quotation input output span, .. } _ =>
        if (TypeTree.rowOf input).isSome then none else
        some (err "firth.syntax.ambiguous-quotation-row" span .validation
          (some s!"{name}:{(TypeTree.quotation input output span).render}")
          (some (" ".intercalate (effect.rowBinders.map (·.name)))))
    | _ => none

private def parseStackEffect (p : Parser) : Except ParseError (StackEffect × Parser) :=
  match current p with
  | none => expected p "("
  | some opening => if !isSymbol "(" opening then expected p "(" else
      -- The tokens up to the `)` that closes the effect. With `nest`, a `(`
      -- inside it, as in `Seq (Seq Int)`, is closed first, and a refinement's
      -- `{ ... }` is not type syntax, so a parenthesis inside it (`inBraces`)
      -- neither opens nor closes anything. A `{` or `;` inside the braces
      -- ends the nested reading with no closer, so that the flat reading
      -- reports the unterminated refinement instead of a later definition's
      -- valid one. A stream that ends first gives its tokens with no closer. At
      -- the end of the source that is the end-of-input report. When a lexical error cut the stream
      -- (`lexicalCut`), the prefix is validated and only some errors are
      -- kept (`definiteInCut`).
      let rec collect (fuel depth : Nat) (inBraces nest : Bool) (q : Parser) (acc : List Token) :
          List Token × Parser × Option Token :=
        if fuel = 0 then (acc.reverse, q, none) else
        match current q with
        | none => (acc.reverse, q, none)
        | some t =>
            if nest && inBraces && (isSymbol "{" t || isSymbol ";" t) then
              (acc.reverse, q, none)
            else if nest && inBraces then
              collect (fuel - 1) depth (!isSymbol "}" t) nest (bump q) (t :: acc)
            else if isSymbol ")" t then
              if depth == 0 then (acc.reverse, bump q, some t)
              else collect (fuel - 1) (depth - 1) inBraces nest (bump q) (t :: acc)
            else if nest && isSymbol "(" t then collect (fuel - 1) (depth + 1) inBraces nest (bump q) (t :: acc)
            else collect (fuel - 1) depth (nest && isSymbol "{" t) nest (bump q) (t :: acc)
      let attempt (collected : List Token × Parser × Option Token) : Except ParseError (StackEffect × Parser) :=
        match collected with
        | (ts, after, closer) =>
          let truncated := closer.isNone
          let closing : Token := closer.getD opening
          let validated : Except ParseError (StackEffect × Parser) :=
              let sub : Parser := { tokens := ts.toArray, index := 0, eofPosition := p.eofPosition, closing := if truncated then none else some closing }
              let parseBinderName (q : Parser) (acc : List LocatedName) : Except ParseError (LocatedName × Parser) :=
                takeIdent q >>= fun (n, s, next) =>
                  if acc.any (fun binder => binder.name == n) then
                    .error (err (if isRowName n then "firth.syntax.duplicate-row" else "firth.syntax.duplicate-type-variable")
                      s .validation none (some n))
                  else .ok ({ name := n, span := s }, next)
              let parseForall (q : Parser) : Except ParseError (List LocatedName × Parser) :=
                let rec more (fuel : Nat) (r : Parser) (acc : List LocatedName) : Except ParseError (List LocatedName × Parser) :=
                  if fuel = 0 then .error (err "firth.syntax.invalid-stack-effect" (eofSpan opening.span.stop) .validation)
                  else match current r with
                    | some t => if isSymbol ";" t then
                        if acc.isEmpty then .error (err "firth.syntax.missing-row-binder" t.span .validation)
                        else .ok (acc.reverse, bump r)
                      else if t.kind == .identifier "forall" then
                        .error (err "firth.syntax.repeated-forall" t.span .validation)
                      else if t.kind == .identifier (kindText t.kind) &&
                          (isRowName (kindText t.kind) || isTypeVariable (kindText t.kind)) &&
                          !(current (bump r)).any (isSymbol ":") then
                        parseBinderName r acc >>= fun (binder, next) => more (fuel - 1) next (binder :: acc)
                      -- A name that is neither, with only names after it up
                      -- to a `;`: it was meant as a binder.
                      else if t.kind == .identifier (kindText t.kind) &&
                          (((r.tokens.toList.drop (r.index + 1)).dropWhile
                            (fun next => next.kind matches .identifier _)).head?).any (isSymbol ";") then
                        .error (err "firth.syntax.invalid-type-binder" t.span .validation none (some (kindText t.kind)))
                      else .error (err "firth.syntax.missing-forall-separator" t.span .delimiter (some ";") none)
                    | none => expected r ";"
                more (ts.length + 1) q []
              let bindersResult : Except ParseError (List LocatedName × Parser) := match current sub with
                | some t => if t.kind == TokenKind.identifier "forall" then
                    parseForall (bump sub) >>= fun result =>
                      if (current result.2).any (fun next => next.kind == TokenKind.identifier "forall") then
                        .error (err "firth.syntax.repeated-forall" (current result.2 |>.get!).span .validation)
                      else .ok result
                  else
                    if isRowName (kindText t.kind) then .error (err "firth.syntax.unbound-row" t.span .validation)
                    else .ok ([], sub)
                | none => .ok ([], sub)
              match bindersResult with
              | .error e => .error e
              | .ok (allBinders, q1) =>
                    let (binders, typeBinders) := allBinders.partition (isRowName ·.name)
                    let rec items (fuel : Nat) (q : Parser) (bound : List String) (acc : List StackItem) : Except ParseError (List StackItem × Parser) :=
                      if fuel = 0 then .error (err "firth.syntax.invalid-stack-effect" (eofSpan opening.span.stop) .validation) else
                      match current q with
                      | none => .ok (acc.reverse, q)
                      | some t => if isSymbol "--" t then .ok (acc.reverse, bump q) else parseStackItem q bound >>= fun (item, next) => items (fuel - 1) next bound (item :: acc)
                    match items (ts.length + 1) q1 (binders.map (fun binder => binder.name)) [] with
                    | .error e => .error e
                    | .ok (input, q2) =>
                        -- A quotation type has a `--` of its own.
                        let separators := (ts.foldl (init := ((0, []) : Nat × List Token)) fun (depth, found) t =>
                          if isSymbol "[" t then (depth + 1, found)
                          else if isSymbol "]" t then (depth - 1, found)
                          else (depth, if depth == 0 && isSymbol "--" t then t :: found else found)).2.reverse
                        match separators with
                        | [] => .error (err "firth.syntax.missing-separator" opening.span .validation (some "--") none)
                        | first :: _ :: _ => .error (err "firth.syntax.multiple-separators" first.span .validation)
                        | [_] =>
                          match items (ts.length + 1) q2 (binders.map (fun binder => binder.name)) [] with
                          | .error e => .error e
                          | .ok (output, q3) => if (current q3).isSome then .error (err "firth.syntax.invalid-stack-effect" (current q3 |>.get!).span .validation)
                            else
                              let effect : StackEffect := { rowBinders := binders, typeBinders, rows := (input ++ output).filterMap (fun x => match x with | StackItem.row n _ => some n | _ => none), input, output, span := mkSpan opening.span.start closing.span.stop }
                              match ambiguousRow effect with
                              | some e => .error e
                              | none => .ok (fillQuotationRows effect, after)
          if !truncated then validated else
          let atCut : Except ParseError (StackEffect × Parser) :=
            expected { p with index := p.tokens.size, closing := none } ")"
          if !p.lexicalCut then atCut else
          -- Policy: a report from the cut stream must be decided by tokens
          -- strictly before the cut. Kept: `multiple-separators` (two `--`
          -- seen), `unnamed-stack-item` (only when a token after the type
          -- is before the cut, since the cut token may change the item),
          -- and the `forall` and row binder errors. These assume that no
          -- second `--` follows the cut (an output item that a later `--`
          -- would turn into an input one; see the todo). Every other code
          -- is dropped on a cut, not only the ones that depend on tokens
          -- after it: the end-of-input report stands in, which `parse`
          -- drops from the cut parse, so the lexical error is reported.
          -- The gaps are listed in the todo
          -- `lexical-error-hides-earlier-parse-error`.
          let definiteInCut (e : ParseError) : Bool :=
            if e.code == "firth.syntax.unnamed-stack-item" then
              ts.any (fun t => t.span.start.offset >= e.primary.stop.offset)
            else
              ["firth.syntax.multiple-separators",
               "firth.syntax.duplicate-row",
               "firth.syntax.repeated-forall", "firth.syntax.missing-row-binder",
               "firth.syntax.missing-forall-separator", "firth.syntax.unbound-row"].contains e.code
          match validated with
          | .error e => if definiteInCut e then .error e else atCut
          -- A prefix that validates is still no effect: the `)` is missing.
          -- (Returning the prefix's effect instead would reach the same
          -- end-of-input report one step later, so this is for clarity.)
          | .ok _ => atCut
      let nested := collect (remaining p + 1) 0 false true (bump p) []
      match nested with
      | (_, _, some _) => attempt nested
      | (_, _, none) =>
          -- A `(` that nothing closes, as in `( a:Int ( -- )`: the effect is
          -- read up to the first `)`, as before types had parenthesised
          -- arguments, so that the report is about that `(`. That reading's
          -- `)` comes before any lexical cut, so the report is the same
          -- whether or not a lexical error follows. When that reading only
          -- runs out inside a parenthesised argument, as in
          -- `( x:Seq (Seq Int)` at the end of the input, and blames its `)`,
          -- the missing `)` is reported where the input ends instead, or the
          -- lexical error that cut the stream is. (That reading never
          -- parses here: a `(` outside a refinement before its `)` is an
          -- error in it, and with none the nested reading closes there too.)
          let flat := collect (remaining p + 1) 0 false false (bump p) []
          match flat, attempt flat with
          | (_, _, some closer), .error e =>
              if e.primary.start.offset < closer.span.start.offset then .error e else attempt nested
          | _, _ => attempt nested

/-- Whether a `record` or `variant` declaration starts at token `i`. Both are
ordinary names in a body, so what follows has to be a type's name with its
parameters, a brace and the start of a member. No body reads so. -/
private def startsTypeDeclaration (tokens : Array Token) (i : Nat) : Bool :=
  let kind (i : Nat) : Option TokenKind := tokens[i]?.map (·.kind)
  let rec afterParams (fuel i : Nat) : Nat := match fuel, kind i with
    | fuel + 1, some (.identifier name) => if isTypeVariable name then afterParams fuel (i + 1) else i
    | _, _ => i
  let brace := afterParams tokens.size (i + 2)
  (kind (i + 1) matches some (.identifier _)) && kind brace == some (.symbol "{") &&
    (kind (brace + 1) matches some (.identifier _)) &&
    match kind i with
    | some (.identifier "record") => kind (brace + 2) == some (.symbol ":")
    | some (.identifier "variant") =>
        (kind (brace + 2) matches some (.symbol ":") | some (.symbol "}") | some (.identifier _))
    | _ => false

/-- The bracket, after token `start`, that closes the last of `pending` (closers,
innermost first), when the brackets that follow close all of them in order
before any `;`. Brackets opened after `start` must close first. The fix says
whether a `;` then ends the word before the next declaration or the end of
the input, whether nothing follows that bracket, or whether the body goes on. -/
private def closesAll (tokens : Array Token) (start : Nat) (pending : List String) :
    Option (String × Span × EarlyEndFix) :=
  -- A declaration's keyword.
  let startsDeclaration (i : Nat) : Bool :=
    match (tokens[i]?.map (·.kind) : Option TokenKind) with
    | some (.symbol ":") => true
    | some (.identifier name) =>
        ["use", "vocab", "import", "export"].contains name || startsTypeDeclaration tokens i
    | _ => false
  let atDeclarationEnd (i : Nat) : Bool :=
    match tokens[i]? with
    | none => true
    -- A `}` here closes the enclosing vocabulary.
    | some t => t.kind == .symbol "}" || startsDeclaration i
  -- A `;` ends the word only outside every bracket opened after the closer.
  let rec ended (fuel i depth : Nat) : Bool :=
    match fuel, tokens[i]? with
    | 0, _ | _, none => false
    | fuel + 1, some t =>
        match startsDeclaration i, t.kind with
        | true, _ => false
        | _, .symbol "[" | _, .symbol "{" => ended fuel (i + 1) (depth + 1)
        -- A closer at depth 0 leaves the word's scope (a vocabulary's `}`), so
        -- no `;` after it can end the word.
        | _, .symbol "]" | _, .symbol "}" => depth != 0 && ended fuel (i + 1) (depth - 1)
        | _, .symbol ";" => depth == 0 || ended fuel (i + 1) depth
        | _, _ => ended fuel (i + 1) depth
  let rec go (fuel i : Nat) (nested pending : List String) : Option (String × Span × EarlyEndFix) :=
    match fuel, tokens[i]? with
    | 0, _ | _, none => none
    | fuel + 1, some t =>
        match t.kind with
        | .symbol ";" => none
        | .symbol "[" => go fuel (i + 1) ("]" :: nested) pending
        | .symbol "{" => go fuel (i + 1) ("}" :: nested) pending
        | .symbol c =>
            if c != "]" && c != "}" then go fuel (i + 1) nested pending
            else match nested, pending with
              | n :: rest, _ => if n == c then go fuel (i + 1) rest pending else none
              | [], [o] =>
                  if o != c then none
                  else if ended (tokens.size - i) (i + 1) 0 then some (c, t.span, .delete)
                  else if atDeclarationEnd (i + 1) then some (c, t.span, .move)
                  else some (c, t.span, .endAfterBody)
              | [], o :: rest => if o == c then go fuel (i + 1) [] rest else none
              | [], [] => none
        | _ => go fuel (i + 1) nested pending
  go (tokens.size - start) start [] pending

/-- Whether the tokens from `p` are `{` and something no sequence literal
starts with: where `match` comes before it, the arms of a match. A literal
with a `[` after it is an arm as other languages write one. -/
private def opensArms (p : Parser) : Bool :=
  (current p).any (isSymbol "{") && match current (bump p) with
    | some t => !isSymbol "}" t && !isSymbol "{" t && ((literalOf t.kind).isNone || (current (bump (bump p))).any (isSymbol "["))
    | none => false

/-- Whether what follows a `match` that names no type is a match as other
languages write it, `match x { ... }` or `match x with | ...`, and not the
call of a word named `match`: names, literals and parentheses, and then arms
or a symbol no item starts with. The arms after another `match` are its own. -/
private partial def matchBeforeValue (p : Parser) (first : Bool := true) : Bool :=
  match current p with
  | some t => match t.kind with
    | .identifier name =>
        !(["locals", "prim", "match"].contains name) && matchBeforeValue (bump p) false
    | .integer _ | .string _ | .character _ | .symbol "(" | .symbol ")" => matchBeforeValue (bump p) false
    | .symbol "{" => !first && opensArms p
    | .symbol "|" | .symbol "=" => true
    | _ => false
  | none => false

/-- The tokens in the braces that open at `p`, when nothing but names,
literals and the symbols of a type are in them, and what comes after. -/
private partial def bracedTokens (p : Parser) : Option (List Token × Parser × Span) :=
  let rec go (q : Parser) (acc : List Token) : Option (List Token × Parser × Span) := do
    let t ← current q
    match t.kind with
    | .symbol "}" => some (acc.reverse, bump q, t.span)
    | .symbol "{" | .symbol "[" | .symbol "]" | .symbol ";" => none
    | _ => go (bump q) (t :: acc)
  if (current p).any (isSymbol "{") then go (bump p) [] else none

/-- Whether the tokens from `p` are braces round what no sequence literal
holds together, as in `{ 1 "nut" }`. -/
private def holdsNoSequence (p : Parser) : Bool :=
  (bracedTokens p).any fun (inside, _) =>
    let types := inside.map fun token => (literalOf token.kind >>= dataLiteral).map (·.dataType)
    types.any fun type => type.isNone || type != types.head?.join

/-- What a sequence literal holds, as written: a value, or a sequence. -/
private inductive Element where
  | value (value : Firth.Interpreter.Literal) (span : Span)
  | sequence (elements : List Element) (span : Span)
  deriving Nonempty

private def Element.span : Element → Span
  | .value (span := span) .. | .sequence (span := span) .. => span

/-- What is known of the type of an element: of `{ }`, that it is a sequence. -/
private inductive ElementType where
  | unknown
  | data (type : Firth.Interpreter.DataType)
  | sequence (element : ElementType)

private def ElementType.join : ElementType → ElementType → Option ElementType
  | .unknown, other | other, .unknown => some other
  | .data left, .data right => if left == right then some (.data left) else none
  | .sequence left, .sequence right => (left.join right).map .sequence
  | _, _ => none

private def ElementType.known? : ElementType → Option Firth.Interpreter.DataType
  | .unknown => none
  | .data type => some type
  | .sequence element => element.known?.map .seq

/-- A type as a program writes it, `Seq ?` for a sequence of what nothing says. -/
private def ElementType.written : ElementType → String
  | .unknown => "?"
  | .data .int => "Int"
  | .data .bool => "Bool"
  | .data .unit => "Unit"
  | .data _ => "Text"
  | .sequence element => match element with
      | .sequence _ => s!"Seq ({element.written})"
      | _ => s!"Seq {element.written}"

/-- The type of an element, or the first one that is of another type than those
before it, with both types. -/
private partial def Element.type : Element → Except (Span × String × String) ElementType
  | .value held _ => .ok (.data held.dataType)
  | .sequence elements _ => (elements.foldlM (init := ElementType.unknown) fun (known : ElementType) (next : Element) => do
      let type ← next.type
      match known.join type with
      | some joined => .ok joined
      | none => .error (next.span, known.written, type.written)).map .sequence

/-- The first `{ }` within. -/
private partial def Element.empty? : Element → Option Span
  | .value .. => none
  | .sequence [] span => some span
  | .sequence elements _ => elements.findSome? Element.empty?

/-- How deep sequences nest in it. -/
private partial def Element.depth : Element → Nat
  | .value .. => 0
  | .sequence elements _ => 1 + (elements.map Element.depth).foldl max 0

private instance : Nonempty Firth.Interpreter.Literal := ⟨.unit⟩

/-- The value of an element of type `type`. -/
private partial def Element.literal (type : Firth.Interpreter.DataType) : Element → Firth.Interpreter.Literal
  | .value held _ => held
  | .sequence elements _ => match type with
      | .seq element => .seq element (elements.map (Element.literal element))
      | _ => .seq type []

mutual
/-- `outer` lists the closers of the brackets around this one, innermost
first, ending with the definition's `;`. -/
private partial def parseItems (p : Parser) (closing : String) (outer : List String := []) :
    Except ParseError (List Item × Parser × Span) :=
  match current p with
  | none => expected p closing
  | some t => if isSymbol closing t then .ok ([], bump p, t.span)
    -- A `;` ends the definition wherever it is, so one inside a quotation or
    -- a `locals` body leaves that bracket open.
    else if isSymbol ";" t then
      let pending := (closing :: outer).filter (· != ";")
      .error { err "firth.syntax.definition-ended-early" t.span .delimiter (some closing) (some ";") with
        closedBy := closesAll p.tokens (p.index + 1) pending }
    else parseItem p (closing :: outer) >>= fun (item, next) =>
      parseItems next closing outer |>.map (fun (items, after, close) => (item :: items, after, close))
private partial def parseItem (p : Parser) (outer : List String := []) : Except ParseError (Item × Parser) :=
  match current p with
  | none => expected p "item"
  | some t => match literalOf t.kind with
    | some lit => .ok ((.literal { span := t.span, value := lit } t.span), bump p)
    | none => match t.kind with
      | .symbol "[" => parseItems (bump p) "]" outer |>.map (fun (xs, after, close) => (.quotation xs (mkSpan t.span.start close.stop), after))
      | .identifier "prim" => parsePrimitiveName (bump p) |>.map (fun (n, s, after) => (.primitive n (mkSpan t.span.start s.stop), after))
      | .identifier "locals" => parseLocals p t outer
      | .identifier "match" =>
          if opensArms (bump p) then .error (err "firth.syntax.match-without-type" t.span .grammar)
          else if matchBeforeValue (bump p) then .error (err "firth.syntax.match-before-value" t.span .grammar)
          else .ok (.word "match" t.span, bump p)
      | .symbol "{" => parseSequence p t
      | .identifier name => if startsTypeDeclaration p.tokens p.index then
          -- The word before the declaration has no `;`.
          let before := (p.tokens[p.index - 1]?).getD t
          let type := (current (bump p)).map (kindText ·.kind)
          .error { err "firth.syntax.definition-not-ended" before.span .delimiter
            (some (" ".intercalate outer)) (some (kindText before.kind)) with
              listed := [name, type.getD ""] }
        else if name ∈ ["dup", "drop", "swap", "dip", "call", "compose", "quote", "if"] then .ok ((.atom name t.span), bump p) else
          parseName p true >>= fun (n, s, after) => match current after with
            | some next =>
                if next.kind == .identifier "match" && (opensArms (bump after) ||
                    -- `V match { }`: no sequence is empty, so this is a match with no arms.
                    (capitalised n && (current (bump after)).any (isSymbol "{") &&
                      (current (bump (bump after))).any (isSymbol "}"))) then
                  parseArms (bump (bump after)) { name := n, span := s } (mkSpan s.start next.span.stop) outer []
                else if n.endsWith ".match" && opensArms after then
                  .error (err "firth.syntax.match-without-type" s .grammar none (some ((n.dropEnd 6).toString)))
                else if capitalised n && (opensArms after || holdsNoSequence after) then
                  .error (err "firth.syntax.record-literal" (mkSpan s.start next.span.stop) .grammar none (some n))
                else .ok (.word n s, after)
            | none => .ok (.word n s, after)
      -- Parentheses only enclose a stack effect.
      | .symbol "(" | .symbol ")" => .error (err "firth.syntax.parenthesis-in-body" t.span .grammar none (some (kindText t.kind)))
      | .symbol text => .error (err "firth.syntax.invalid-item" t.span .grammar none (some text))
      | _ => .error (err "firth.syntax.invalid-item" t.span .grammar)
/-- The arms of a match after its `{`, up to its `}`: each a case, a name in
braces for its payload if the author gives it one, and the body to run for it,
in brackets. -/
private partial def parseArms (p : Parser) (type : LocatedName) (keyword : Span) (outer : List String)
    (arms : List (MatchArm (List Item))) : Except ParseError (Item × Parser) :=
  match current p with
  | none => expected p "}"
  | some t => match t.kind with
    | .symbol "}" =>
        .ok (.matchOn type arms.reverse keyword (mkSpan keyword.start t.span.stop), bump p)
    | .symbol "_" => .error { err "firth.syntax.wildcard-arm" t.span .grammar none (some type.name) with
        onlyCase := match arms with | [only] => some s!"{type.name}.is-{only.caseName.name}" | _ => none }
    | .symbol ";" =>
        -- Between two arms it was meant to separate them.
        if (current (bump p)).any (·.kind matches .identifier _) &&
            (current (bump (bump p))).any (fun t => isSymbol "[" t || isSymbol "{" t) &&
            !startsTypeDeclaration p.tokens (p.index + 1) then
          .error (err "firth.syntax.arm-separator" t.span .grammar none (some ";")) else
        .error { err "firth.syntax.definition-ended-early" t.span .delimiter (some "}") (some ";") with
        closedBy := closesAll p.tokens (p.index + 1) (("}" :: outer).filter (· != ";")), listed := ["match"] }
    | .symbol "," | .symbol "|" =>
        .error (err "firth.syntax.arm-separator" t.span .grammar none (some (kindText t.kind)))
    | .identifier name =>
        if (literalOf t.kind).isSome then
          .error (err "firth.syntax.literal-arm" t.span .validation (some type.name) (some name)) else
        let arm : LocatedName := { name, span := t.span }
        if name.contains '.' then
          .error (err "firth.syntax.qualified-case" t.span .validation
            (some ((name.splitOn ".").getLastD name)) (some name)) else
        let body (opening : Token) (bodyAt : Parser) (binder : Option (LocatedName × Span)) :
            Except ParseError (Item × Parser) :=
          parseItems (bump bodyAt) "]" ("}" :: outer) >>= fun (body, after, close) =>
            let bodySpan := mkSpan opening.span.start close.stop
            let body := match binder with
              | some (bound, braces) => [.locals [bound] body (mkSpan braces.start close.stop)]
              | none => body
            parseArms after type keyword outer
              ({ caseName := arm, binder := binder.map (·.2), body, bodySpan
                 span := mkSpan t.span.start close.stop } :: arms)
        match current (bump p) with
        | some next => match next.kind with
          | .symbol "[" => body next (bump p) none
          | .symbol "{" =>
              let noBody := .error { err "firth.syntax.arm-body" next.span .grammar none (some "{") with listed := [name] }
              match bracedTokens (bump p) with
              | none => noBody
              | some (inside, after, close) =>
                  let braces := mkSpan next.span.start close.stop
                  if inside.isEmpty then
                    .error (err "firth.syntax.empty-arm-binder" braces .validation none (some name)) else
                  match current after with
                  | none => expected after "["
                  | some opening =>
                      -- `some { x } => [ x ]`: what is wrong comes after the
                      -- braces, unless another arm or the end does.
                      let named := inside.length == 1 && inside.any fun t => match t.kind with
                        | .identifier bound => validWordName bound
                        | _ => false
                      let nextArm := isSymbol "}" opening || ((opening.kind matches .identifier _) &&
                        (current (bump after)).any fun t => isSymbol "[" t || isSymbol "{" t)
                      if !isSymbol "[" opening then
                        if named && !nextArm then
                          .error { err "firth.syntax.arm-body" opening.span .grammar none (some (kindText opening.kind)) with
                            listed := [name] }
                        else noBody
                      else
                      if inside.length > 1 then
                        .error (err "firth.syntax.arm-binder-names" braces .validation none (some name))
                      else match parseName (bump (bump p)) false with
                        | .ok (bound, span, _) => body opening after (some ({ name := bound, span }, braces))
                        | .error _ => .error { err "firth.syntax.arm-binder-names" braces .validation none (some name) with
                            listed := inside.map (kindText ·.kind) }
          -- `some(v) => ...` and `some v -> ...`, as other languages bind a
          -- payload, and `some => ...`.
          | .symbol "(" | .identifier _ =>
              let bound := [current (bump p), current (bump (bump p))].findSome? fun
                | some { kind := .identifier bound, .. } => if validWordName bound then some bound else none
                | _ => none
              .error { err "firth.syntax.arm-binding" (mkSpan t.span.start next.span.stop) .grammar none (some name) with
                listed := bound.toList }
          | .symbol other =>
              .error (err "firth.syntax.arm-body" next.span .grammar none (some other) |> fun e => { e with listed := [name] })
          | _ => .error (err "firth.syntax.arm-body" next.span .grammar none (some (kindText next.kind)) |>
              fun e => { e with listed := [name] })
        | none => expected (bump p) "["
    | .integer _ | .string _ | .character _ =>
        .error (err "firth.syntax.literal-arm" t.span .validation (some type.name) (some (kindText t.kind)))
    | other => .error (err "firth.syntax.malformed-match" t.span .grammar (some "case [ body ]") (some (kindText other)))

/-- The elements of a sequence literal whose `{` is `start`. -/
private partial def parseElements (p : Parser) (start : Token) (acc : List Element := []) :
    Except ParseError (Element × Parser) :=
  match current p with
  | none => expected p "}"
  | some t =>
      if isSymbol "}" t then .ok (.sequence acc.reverse (mkSpan start.span.start t.span.stop), bump p) else
      if isSymbol "{" t then parseElements (bump p) t >>= fun (inner, after) => parseElements after start (inner :: acc) else
      match literalOf t.kind >>= dataLiteral with
      | some value => parseElements (bump p) start (.value value t.span :: acc)
      | none => .error (err "firth.syntax.invalid-sequence-element" t.span .validation
          (some "a literal") (some (kindText t.kind)))

/-- `{ 1 2 3 }`, `{ "a" "b" }` or `{ { 1 } { } }`: every element a literal, and
all of one type. An empty sequence takes its type from an element beside it; one
with none is written `prim seq.empty`. -/
private partial def parseSequence (p : Parser) (start : Token) : Except ParseError (Item × Parser) :=
  parseElements (bump p) start >>= fun (whole, after) =>
    let span := whole.span
    if whole.depth > maxSequenceNesting then
      .error (err "firth.syntax.sequence-nesting" span .validation none (some (toString maxSequenceNesting))) else
    match whole.type with
    | .error (at_, before, found) =>
        .error (err "firth.syntax.mixed-sequence" at_ .validation (some before) (some found))
    | .ok type => match type.known?, type.known?.map fun type => whole.literal type with
        | some (.seq element), some (.seq _ values) => .ok (.literal { span, value := .sequence element values } span, after)
        | _, _ => .error (err "firth.syntax.empty-sequence" (whole.empty?.getD span) .validation (some "at least one element") none)

private partial def parseLocals (p : Parser) (start : Token) (outer : List String := []) :
    Except ParseError (Item × Parser) :=
  takeSymbol (bump p) "{" >>= fun q =>
    let rec names (fuel : Nat) (r : Parser) (acc : List LocatedName) : Except ParseError (List LocatedName × Parser × Span) :=
      if fuel = 0 then expected r "}" else
      match current r with
      | none => expected r "}"
      | some t => if isSymbol "}" t then if acc.isEmpty then .error (err "firth.syntax.empty-locals" t.span .validation) else .ok (acc.reverse, bump r, t.span)
        else parseName r false >>= fun (n, s, after) => names (fuel - 1) after ({ name := n, span := s } :: acc)
    names (remaining q + 1) q [] >>= fun (ns, afterNames, _) =>
      takeSymbol afterNames "{" >>= fun bodyOpen =>
        parseItems bodyOpen "}" outer |>.map (fun (xs, after, close) => (.locals ns xs (mkSpan start.span.start close.stop), after))
end

/-- The names of an `export` declaration, up to its `;`. -/
private partial def parseExportNames (p : Parser) (acc : List LocatedName) :
    Except ParseError (List LocatedName × Parser) :=
  match current p with
  | some t => if isSymbol ";" t then
        if acc.isEmpty then expected p "a word name" else .ok (acc.reverse, bump p)
      else parseName p true >>= fun (n, s, after) => parseExportNames after ({ name := n, span := s } :: acc)
  | none => expected p ";"

/-- The parameters of a type declaration, up to its `{`. -/
private partial def parseTypeParams (p : Parser) (type : LocatedName) (acc : List LocatedName) :
    Except ParseError (List LocatedName × Parser) :=
  match current p with
  | some t => match t.kind with
    | .symbol "{" => .ok (acc.reverse, bump p)
    | .identifier name =>
        if !isTypeVariable name then
          .error (err "firth.syntax.invalid-type-parameter" t.span .validation (some type.name) (some name))
        else if acc.any (·.name == name) then
          .error (err "firth.type.duplicate-type-parameter" t.span .validation (some type.name) (some name))
        else parseTypeParams (bump p) type ({ name, span := t.span } :: acc)
    | other => .error (err "firth.syntax.malformed-type-declaration" t.span .grammar (some "{") (some (kindText other)))
  | none => expected p "{"

/-- The names of the types a program does not declare. A case written
beside one of them, as in `variant Shape { circle Int }`, was meant to have
it as its payload. -/
private def builtInTypes : List String :=
  ["Int", "Bool", "Seq", "Unit", "Text", "World"]

/-- The names straight after `p` that a type written there would take, the
first token being the type `name`: the argument of a `Seq`. -/
private def typeWith (p : Parser) (name : String) : String × Parser :=
  match name, ((current (bump p)).map (·.kind) : Option TokenKind) with
  | "Seq", some (.identifier element) => (s!"Seq {element}", bump (bump p))
  | _, _ => (name, bump p)

/-- The report of the type `name` at `p`, where a member of `kind` should
start. `acc` are the members before it, the last first. A capitalised case
without a payload just before it is likely part of the type too. -/
private def strayType (p : Parser) (span : Span) (kind : TypeKind) (acc : List MemberDecl) (name : String) :
    ParseError :=
  let (written, after) := typeWith p name
  if kind == .record then
    -- `Int a`, as in C.
    let field := match ((current after).map (·.kind) : Option TokenKind) with
      | some (.identifier field) => if capitalised field || (current (bump after)).any (isSymbol ":") then none else some field
      | _ => none
    err "firth.syntax.type-without-field" span .grammar (some s!"{field.getD "a"}:{written}") (some written)
  else
    let isType (member : MemberDecl) := member.type.isNone && capitalised member.name.name
    let heads := (acc.takeWhile isType).reverse.map (·.name.name)
    let written := " ".intercalate (heads ++ [written])
    match acc.dropWhile isType with
    | { name := «case», type := some type } :: _ =>
        { err "firth.syntax.malformed-payload" span .grammar none (some name) with listed := [case.name, type.name] }
    | { name := «case», type := none } :: _ =>
        err "firth.syntax.malformed-payload" span .grammar (some s!"{case.name}:{written}") (some name)
    | [] => err "firth.syntax.malformed-payload" span .grammar none (some name)

/-- The members of a type declaration, up to its `}`; `opening` is its `{`. -/
private partial def parseMembers (p : Parser) (opening : Span) (kind : TypeKind) (type : LocatedName)
    (params : List String) (acc : List MemberDecl) : Except ParseError (List MemberDecl × Parser × Span) :=
  let separator (t : Token) (text : String) : Except ParseError (List MemberDecl × Parser × Span) :=
    .error (err "firth.syntax.member-separator" t.span .grammar (some kind.keyword) (some text))
  let unclosed : Except ParseError (List MemberDecl × Parser × Span) :=
    .error (err "firth.syntax.type-not-closed" (mkSpan type.span.start opening.stop) .delimiter (some kind.keyword) (some type.name))
  match current p with
  | none => expected p "}"
  | some t => match t.kind with
    | .symbol "}" => .ok (acc.reverse, bump p, t.span)
    | .symbol "," | .symbol ";" | .symbol "|" => separator t (kindText t.kind)
    -- A word's definition: this `:`, or the one of a name and `( `.
    | .symbol ":" => unclosed
    | .identifier name =>
        if startsTypeDeclaration p.tokens p.index || startsOther name then unclosed else
        if !isWordName name then
          .error (err "firth.syntax.invalid-name" t.span .validation (some (if kind == .record then "field name" else "case name")) (some name))
        else
        let member (type : Option TypeExpr) : MemberDecl := { name := { name, span := t.span }, type }
        match current (bump p) with
        | some colon =>
            if isSymbol ":" colon then
              let typeAt := bump (bump p)
              if (current typeAt).any (·.kind matches .identifier _) &&
                  (current (bump typeAt)).any (isSymbol "(") && !acc.isEmpty &&
                  !(current typeAt).any (capitalised <| kindText ·.kind) then unclosed else
              match bracketed typeAt with
              | some close =>
                  .error (err "firth.syntax.bracketed-type" (mkSpan t.span.start close.stop) .grammar (some kind.keyword) (some name))
              | none =>
              parseType [] typeAt >>= fun (written, after) =>
                parseMembers after opening kind type params (member (some written) :: acc)
            else if kind == .record then
              if builtInTypes.contains name || params.contains name || capitalised name then
                .error (strayType p t.span kind acc name)
              else .error (err "firth.syntax.field-without-type" t.span .grammar none (some name))
            else if isSymbol "(" colon || isSymbol "{" colon || isSymbol "[" colon then
              -- `Some(T)`: the first type in the brackets, if one is there.
              let inside := (p.tokens.toList.drop (p.index + 2)).takeWhile fun token =>
                ![")", "}", "]"].any (isSymbol · token)
              let held := inside.zipIdx.findSome? fun (token, offset) => match token.kind with
                | .identifier type => if capitalised type then
                    some (typeWith { p with index := p.index + 2 + offset } type).1 else none
                | _ => none
              .error (err "firth.syntax.malformed-payload" (mkSpan t.span.start colon.span.stop) .grammar
                (some s!"{name}:{held.getD "Int"}") (some name))
            else if builtInTypes.contains name || params.contains name then
              .error (strayType p t.span kind acc name)
            else parseMembers (bump p) opening kind type params (member none :: acc)
        | none => expected (bump p) "}"
    | other => .error (err "firth.syntax.malformed-type-declaration" t.span .grammar
        (some (if kind == .record then "a field, as in `id:Int`" else "a case, as in `some:Int` or `none`"))
        (some (kindText other)))
where
  /-- Whether `name`, at `p`, starts an `export`, `use`, `vocab` or `import`
  rather than a member of that name, which has its own report. A record's
  member has a `:` next; in a variant the whole declaration has to be there. -/
  startsOther (name : String) : Bool :=
    let next := current (bump p)
    let ends (p : Parser) : Bool :=
      ((p.tokens.toList.drop p.index).dropWhile (·.kind matches .identifier _)).head?.any (isSymbol ";")
    ["export", "use", "vocab", "import"].contains name && !next.any (isSymbol ":") &&
      (kind == .record || match name with
        | "import" => next.any (·.kind matches .string _)
        | "vocab" => (next.any (·.kind matches .identifier _)) && (current (bump (bump p))).any (isSymbol "{")
        | _ => ends (bump p))
  /-- The bracket that closes the one at `p`, when a type is written in
  brackets and is no quotation's. -/
  bracketed (p : Parser) : Option Span :=
    match ((current p).map (·.kind) : Option TokenKind) with
    | some (.symbol "(") => closing (bump p) ")"
    | some (.symbol "{") => closing (bump p) "}"
    | some (.symbol "[") => closing (bump p) "]"
    | _ => none
  closing (p : Parser) (closer : String) : Option Span :=
    let rest := (p.tokens.toList.drop p.index).takeWhile fun token => token.kind != .symbol closer
    if rest.any (isSymbol "--") then none else (p.tokens[p.index + rest.length]?).map (·.span)

/-- A `record` or `variant` declaration from its keyword, at `t`. -/
private def parseTypeDecl (p : Parser) (t : Token) (kind : TypeKind) : Except ParseError (TypeDecl × Parser) :=
  takeIdent (bump p) >>= fun (name, span, q) =>
    if !isWordName name then
      .error (err "firth.syntax.invalid-name" span .validation (some "type name") (some name))
    else if !name.front.isUpper then
      .error (err "firth.type.type-name-case" span .validation
        (some (name.capitalize)) (some name))
    else if builtInTypes.contains name || isTypeVariable name then
      .error (err "firth.type.reserved-type-name" span .validation (some kind.keyword) (some name))
    else
      let type : LocatedName := { name, span }
      parseTypeParams q type [] >>= fun (params, r) =>
        parseMembers r ((p.tokens[r.index - 1]?).getD t).span kind type (params.map (·.name)) [] |>.map fun (members, after, close) =>
          ({ kind, name := type, params, members, span := mkSpan t.span.start close.stop }, after)

/-- What reads the declarations: it stops at an error, and keeps the words
before it that did not parse, the last first. -/
private abbrev Reader := ExceptT ParseError (StateM (List BrokenWord))

/-- Where the reader can go on after an error in a body that starts at token
`start`: past the first `;`, when that can only be the end of the word. The
end of the file, the `}` of a vocabulary or the start of a declaration, one
that may stand there (`inVocabulary`), comes straight after it, and nothing
before it may be a part of another declaration. In any other case it is not
certain where the word ends. -/
private partial def wordEnd (p : Parser) (inVocabulary : Bool) (start : Nat) : Option Nat :=
  let kind (i : Nat) : Option TokenKind := p.tokens[i]?.map (·.kind)
  -- `record` and `variant` are names too, as in `record Record.next` and
  -- `record Result match { ... }`.
  let startsType (i : Nat) : Bool := match kind i, kind (i + 1) with
    | some (.identifier word), some (.identifier name) =>
        ["record", "variant"].contains word && !name.contains '.' && name != "locals" &&
          (kind (i + 2) == some (.symbol "{") || (name.front.isUpper && kind (i + 2) != some (.identifier "match")))
    | _, _ => false
  match kind start with
  | some (.symbol ";") =>
      let named := kind (start + 2) matches some (.identifier _)
      let ends := match kind (start + 1) with
        | none => !p.lexicalCut
        -- Of no vocabulary, or the end inside one: `parseDeclarations` says.
        | some (.symbol "}") => true
        | some (.symbol ":") => named
        | some (.identifier name) => named && (["use", "record", "variant"].contains name ||
            (!inVocabulary && ["export", "vocab"].contains name))
        | _ => false
      if ends then some (start + 1) else none
  | none | some (.symbol ":") | some (.symbol "(") | some (.symbol ")") => none
  | some (.identifier name) => if ["import", "export", "use", "vocab"].contains name || startsType start then none
      else wordEnd p inVocabulary (start + 1)
  | _ => wordEnd p inVocabulary (start + 1)

/-- The error of a word that did not parse. Where its brackets do not close, it
says which are open, and, of the single changes that close them, which the word
type-checks with. `accepts` says whether it does with the body it is given and
what is left of the work it may do, or none when that was not enough. Without
it, or when `work` does not suffice for every change, none is suggested. -/
def BrokenWord.explained (word : BrokenWord) (work : Nat := 0)
    (accepts : Option (List Item → Nat → Option (Bool × Nat)) := none)
    (hides : String → Bool := fun _ => false) : ParseError := Id.run do
  let error := { word.error with word := some word.name }
  if !["firth.syntax.invalid-item", "firth.syntax.malformed-match", "firth.syntax.definition-ended-early",
      "firth.syntax.unexpected-eof"].contains error.code then error else
  let tokens := word.body.toArray
  let some (stop, «open») := Brackets.stopOf tokens | error
  -- Where the parser stopped for another reason, the brackets are not it.
  let same := match tokens[stop]? with
    | some token => token.span == error.primary
    | none => (tokens.back?).any (·.span.stop.offset ≤ error.primary.start.offset)
  if !same then error else
  let report (outcome : Brackets.Outcome) : ParseError :=
    { error with brackets := some { word := word.name, «open», outcome } }
  -- Whether the word type-checks with these tokens, and the work left.
  let check (tokens : Array Token) (left : Nat) : Option (Bool × Nat) := do
    let accepts ← accepts
    -- Reading them is work too.
    if left < tokens.size then none else
    match parseItems { tokens, index := 0, eofPosition := error.primary.stop } ";" with
    | .ok (body, after, _) => if (current after).isSome then pure (false, left - tokens.size) else accepts body (left - tokens.size)
    | .error _ => pure (false, left - tokens.size)
  if «open».isEmpty && stop == tokens.size then
    let ended := tokens.push { kind := .symbol ";", span := (tokens.back?.map (·.span)).getD error.primary }
    report (Brackets.unended tokens ((check ended work).any (·.1))) else
  if accepts.isNone then report .untried else
  let some (edits, left) := Brackets.closingEdits tokens work hides | report .untried
  let rec accepted (left : Nat) (found : List Brackets.Edit) : List Brackets.Edit → Option (List Brackets.Edit)
    | [] => some found.reverse
    | edit :: rest => do
        let (fits, left) ← check (edit.apply tokens) left
        accepted left (if fits then edit :: found else found) rest
  match accepted left [] edits with
  | none => report .untried
  | some [] => report .noneFits
  | some [edit] => report (.likely (Brackets.repairOf tokens edit) true)
  | some several =>
      if !Brackets.indents tokens then report .several else
      let faults := several.map fun edit => (edit, Brackets.layoutFaults tokens edit)
      let least := ((faults.map (·.2)).min?).getD 0
      match faults.filter (·.2 == least) with
      | [(edit, _)] => report (.likely (Brackets.repairOf tokens edit) false)
      | _ => report .several

/-- `importsOpen` is whether an `import` may still come here: only at the top
level, before any other declaration. `vocabulary` is the one around them. An
error is that of the file, except in the body of a word that is certain to end
where it seems to (`wordEnd`): then the next declaration is read. -/
private partial def parseDeclarations (p : Parser) (vocabulary : Option String) (importsOpen : Bool := false) :
    Reader (List Declaration × Parser × Option Span) := do
  let andThen (one : Declaration) (p : Parser) (importsOpen : Bool := false) := do
    let (declarations, rest) ← parseDeclarations p vocabulary importsOpen
    pure (one :: declarations, rest)
  -- An error in how the vocabularies close. After a word whose brackets do not
  -- close, that may be the cause, so the first such word has the only report.
  let misclosed (e : ParseError) : Reader (List Declaration × Parser × Option Span) := do
    match (← get).getLast? with
    | some word => set ([] : List BrokenWord); throw word.explained
    | none => throw e
  match current p with
  | none =>
      if vocabulary.isNone then return ([], p, none) else
      match expected (α := Unit) p "}" with
      | .error e => if p.lexicalCut then throw e else misclosed e
      | .ok _ => return ([], p, none)
  | some t =>
  if vocabulary.isSome && isSymbol "}" t then return ([], bump p, some t.span)
  match t.kind with
  | .identifier "import" =>
      if !importsOpen then throw (err "firth.syntax.misplaced-import" t.span .validation)
      match current (bump p) with
      | some { kind := .string path, span := pathSpan } =>
          andThen (.import { path, span := mkSpan t.span.start pathSpan.stop }) (← takeSymbol (bump (bump p)) ";") true
      | _ => expected (bump p) "a quoted file path"
  | .identifier "export" =>
      if vocabulary.isSome then throw (err "firth.syntax.misplaced-export" t.span .validation)
      let (names, after) ← parseExportNames (bump p) []
      andThen (.export names (mkSpan t.span.start (lastStop after t.span.stop))) after
  | .identifier "use" =>
      let (name, nameSpan, p1) ← parseName (bump p) true
      let (alias, p2) ← if (current p1).any (·.kind == .identifier "as") then
          (parseName (bump p1) false).map fun (alias, _, rest) => (some alias, rest)
        else pure (none, p1)
      let after ← takeSymbol p2 ";"
      andThen (.use { name, alias, span := mkSpan t.span.start (lastStop after nameSpan.stop) }) after
  | .identifier "vocab" =>
      if vocabulary.isSome then throw (err "firth.syntax.nested-vocabulary" t.span .validation)
      let (name, nameSpan, p1) ← parseName (bump p) false
      let (declarations, after, close) ← parseDeclarations (← takeSymbol p1 "{") (some name)
      andThen (.vocabulary name declarations (mkSpan t.span.start (close.map (·.stop) |>.getD nameSpan.stop))) after
  | .symbol ":" =>
      let (name, _, p1) ← parseName (bump p) false
      let (effect, p2) ← parseStackEffect p1
      match parseItems p2 ";" with
      | .ok (body, after, close) =>
          andThen (.word { name, effect, body, span := mkSpan t.span.start close.stop }) after
      | .error error =>
          let next := wordEnd p vocabulary.isSome p2.index
          -- Up to the token the error is at, with it when it is one of the body's.
          let read := fun (_ : Unit) => match p.tokens.findIdx? (·.span.start.offset ≥ error.primary.start.offset) with
            | some i => if (p.tokens[i]?).any (isSymbol ":") then i else i + 1
            | none => p.tokens.size
          let word : BrokenWord := { name := (vocabulary.elim "" (· ++ ".")) ++ name, error
                                     body := (p.tokens.extract p2.index (next.getD (read ()))).toList }
          let some next := next | throw word.explained
          modify (word :: ·)
          andThen (.word { name, effect, body := [], broken := true
                           span := mkSpan t.span.start (((p.tokens[next - 1]?).map (·.span.stop)).getD t.span.stop) })
            { p with index := next }
  | .identifier "record" =>
      let (type, after) ← parseTypeDecl p t .record
      andThen (.type type) after
  | .identifier "variant" =>
      let (type, after) ← parseTypeDecl p t .variant
      andThen (.type type) after
  | .identifier name => throw (err "firth.syntax.invalid-declaration" t.span .grammar none
      (if ["struct", "type", "enum", "data", "union", "fn", "def", "let", "Record", "Variant"].contains name then some name else none))
  -- `record Item { ... };`
  | .symbol ";" => throw (err "firth.syntax.invalid-declaration" t.span .grammar none
      (if p.index > 0 && (p.tokens[p.index - 1]?).any (isSymbol "}") then some ";" else none))
  | .symbol "}" => misclosed (err "firth.syntax.invalid-declaration" t.span .grammar)
  | _ => throw (err "firth.syntax.invalid-declaration" t.span .grammar)

/-- The first name written with a `_` touching it, as in `white_took` or
`_helper`, which `lex` keeps whole. The report gives the name with `-` for
`_` as an example rename, unless that is no name or the file already uses
it. -/
private def underscoreError (tokens : List Token) : Option ParseError :=
  tokens.findSome? fun token => match token.kind with
    | .identifier written =>
        if written.contains '_' then
          -- Leading `_`s are dropped, since a name cannot start with `-`;
          -- an example that is still no name, or that the file already
          -- uses, is not offered.
          let renamed := (written.dropWhile (· = '_')).toString.map fun x => if x = '_' then '-' else x
          let taken := tokens.any (·.kind == .identifier renamed)
          some (err "firth.syntax.underscore-in-name" token.span .lexical
            (if taken || !validWordName renamed then none else some renamed) (some written))
        else none
    | _ => none

/-- What the parser read of a file. -/
structure Reading where
  /-- The words that did not parse and that it went on after, in source order. -/
  words : List BrokenWord := []
  /-- The error it stopped at. -/
  stop : Option ParseError := none
  /-- The file, with those words marked (`broken`), when it did not stop. -/
  file : Option SourceFile := none

/-- The syntax errors of a file, in source order. -/
def Reading.errors (reading : Reading) : List ParseError :=
  reading.words.map (·.explained) ++ reading.stop.toList

/-- Parses a file up to the first error, or past it where it is in the body of
a word that is certain to end where it seems to (`parseDeclarations`). -/
def parseEach (source : String) : Reading :=
  let initial := startPos
  -- The words before `stop`, and it.
  let stopped (words : List BrokenWord) (stop : ParseError) : Reading :=
    { words := (ended words).filter (·.error.primary.start.offset < stop.primary.start.offset), stop := some stop }
  match lex { chars := source.toList, position := initial } [] with
  | .error (e, before) =>
      -- The lexer stops at its error, so the tokens read before it are
      -- parsed to find an error that comes first in the source. Running out
      -- of those tokens is the cut, not a mistake of the program, so an
      -- end-of-input report from them is not one.
      let tokens := before.reverse
      let truncated : Parser := { tokens := tokens.toArray, index := 0, eofPosition := e.primary.start, lexicalCut := true }
      let (read, words) := (parseDeclarations truncated none true).run []
      let earlier : Option ParseError := match read with
        | .error pe =>
            if pe.code == "firth.syntax.unexpected-eof" then none
            -- The cut hides what follows the `;`, so only a fix that needs a
            -- real `;` before it is known: `move` and `endAfterBody` say that
            -- none follows the closer.
            else some { pe with closedBy := pe.closedBy.filter (fun (_, _, f) => f == .delete) }
        | .ok _ => none
      -- The earliest start wins; on equal starts the first listed does: the
      -- underscore, then the lexical error, then the parse error. Only a
      -- `quote-in-name` report can tie with a parse error (the cut falls in
      -- the name), and it describes what was written.
      let candidates := [underscoreError tokens].filterMap id ++ [e] ++ [earlier].filterMap id
      let first : Option ParseError := candidates.foldl (fun best c => match best with
        | some b => if c.primary.start.offset < b.primary.start.offset then some c else some b
        | none => some c) none
      stopped words (first.getD e)
  | .ok result =>
      let p : Parser := { tokens := result.tokens.toArray, index := 0, eofPosition := result.endPosition }
      let underscore := underscoreError result.tokens
      -- An error before the first name with a `_` is reported as it is;
      -- from there on, the name is.
      let first (e : ParseError) : ParseError := match underscore with
        | some u => if e.primary.start.offset < u.primary.start.offset then e else u
        | none => e
      let (read, words) := (parseDeclarations p none true).run []
      match read with
      | .error e => stopped words (first e)
      | .ok (declarations, _) =>
        if let some u := underscore then stopped words u
        else
          let scannedEnd := source.toList.foldl advance initial
          let sourceEnd := { scannedEnd with offset := source.toUTF8.size }
          { words := ended words, file := some { declarations, span := mkSpan initial sourceEnd } }
where
  /-- In source order. Their `;` ends them, so what follows it says nothing
  about it (`closedBy`). -/
  ended (words : List BrokenWord) : List BrokenWord :=
    words.reverse.map fun word => { word with error := { word.error with closedBy := none } }

/-- Parses a file that has to parse as a whole. -/
def parse (source : String) : ParseOutput :=
  let reading := parseEach source
  match reading.errors, reading.file with
  | [], some file => .success file
  | errors, _ => .failure errors

end Firth.Elaborator
