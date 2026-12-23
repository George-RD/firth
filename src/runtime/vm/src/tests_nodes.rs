// Values of declared types: the declarations, the operations, the encoding and
// the JSON form, and values too deep for the native stack. Expected values
// and bytes are written by hand from `target-spec.md` §2, §3 and §7.

fn named(name: &str) -> DataType {
    DataType::Named(Arc::from(name))
}

type Fields<'a> = &'a [(&'a str, DataType)];
type Cases<'a> = &'a [(&'a str, Fields<'a>)];

fn declare(types: &[(&str, Cases<'_>)]) -> Vec<TypeDecl> {
    types
        .iter()
        .map(|(name, cases)| TypeDecl {
            name: String::from(*name),
            cases: cases
                .iter()
                .map(|(name, fields)| CaseDecl {
                    name: String::from(*name),
                    fields: fields
                        .iter()
                        .map(|(name, data_type)| (String::from(*name), data_type.clone()))
                        .collect(),
                })
                .collect(),
        })
        .collect()
}

/// A list of integers, a tree that holds its children in a sequence or in two
/// fields, a record of a text and the two, and a type whose cases have the same
/// fields.
fn node_types() -> Declarations {
    let seq = |element| DataType::Seq(Arc::new(element));
    Declarations::new(declare(&[
        (
            "Tree",
            &[
                ("leaf", &[]),
                (
                    "many",
                    &[("label", DataType::Int), ("kids", seq(named("Tree")))],
                ),
                ("two", &[("left", named("Tree")), ("right", named("Tree"))]),
            ],
        ),
        (
            "Chain",
            &[
                ("end", &[]),
                ("link", &[("head", DataType::Int), ("tail", named("Chain"))]),
            ],
        ),
        (
            "Pair(Text,@Tree)",
            &[(
                "pack",
                &[
                    ("name", DataType::Text),
                    ("chain", named("Chain")),
                    ("trees", seq(named("Tree"))),
                ],
            )],
        ),
        (
            "Side",
            &[
                ("left", &[("at", DataType::Int)]),
                ("right", &[("at", DataType::Int)]),
            ],
        ),
    ]))
    .expect("well formed")
}

fn node(name: &str, case: u32, fields: Vec<Value>) -> Value {
    Value::Node(Arc::new(Node::new(name, case, fields)))
}

fn chain(items: &[i64]) -> Value {
    items
        .iter()
        .rev()
        .fold(node("Chain", 0, vec![]), |tail, head| {
            node("Chain", 1, vec![Value::Int(*head), tail])
        })
}

fn leaf() -> Value {
    node("Tree", 0, vec![])
}

fn many(label: i64, kids: Vec<Value>) -> Value {
    let kids = seq_of(named("Tree"), kids);
    node("Tree", 1, vec![Value::Int(label), kids])
}

fn two(left: Value, right: Value) -> Value {
    node("Tree", 2, vec![left, right])
}

fn side(case: u32, at: i64) -> Value {
    node("Side", case, vec![Value::Int(at)])
}

fn pack(name: &[u8], items: &[i64], trees: Vec<Value>) -> Value {
    let trees = seq_of(named("Tree"), trees);
    node("Pair(Text,@Tree)", 0, vec![text(name), chain(items), trees])
}

/// An image of `words` with the types of `node_types`, sealed and decoded.
fn node_image(words: &[(&str, &str)]) -> Image {
    let words = words
        .iter()
        .map(|(name, code)| fixture_word(name, node_code(code)))
        .collect();
    let image = seal_image_with_types(1, node_types(), words);
    decode(&encode_image(&image)).expect("well-formed program")
}

/// The fixture notation, with `{ ... }` for a quotation, since a key can hold
/// the brackets and commas that the notation uses itself.
fn node_code(code: &str) -> Vec<Instruction> {
    fn read<'a>(tokens: &mut impl Iterator<Item = &'a str>) -> Vec<Instruction> {
        let mut code = Vec::new();
        while let Some(token) = tokens.next() {
            code.push(match token {
                "}" => break,
                "{" => q_(read(tokens)),
                token => fixture_instruction(token).expect("an instruction"),
            });
        }
        code
    }
    read(&mut code.split_whitespace())
}

fn run_nodes(operands: &[Value], code: &str) -> Result<Vec<Value>, VmError> {
    // `execute_diagnostic_entry` cross-checks with the production executor.
    execute_report_with_stack(
        &node_image(&[("main", code)]),
        operands.to_vec(),
        DEFAULT_FUEL,
        &default_registry(),
    )
    .map(|report| report.stack)
}

/// Runs on a thread with a native stack of so many KiB. No recursion of a
/// million levels fits in any size used here.
fn on_stack_of<T: Send + 'static>(
    kibibytes: usize,
    body: impl FnOnce() -> T + Send + 'static,
) -> T {
    std::thread::Builder::new()
        .stack_size(kibibytes << 10)
        .spawn(body)
        .expect("thread starts")
        .join()
        .expect("no panic")
}

#[test]
fn every_operation_of_a_declared_type() {
    let int = Value::Int;
    let fault = || Err(VmError::PrimitiveFault);
    type Case = (Vec<Value>, &'static str, Result<Vec<Value>, VmError>);
    let cases: Vec<Case> = vec![
        (vec![], "prim:node.make[Tree,0]", Ok(vec![leaf()])),
        // The last field is on top.
        (
            vec![int(7), chain(&[])],
            "prim:node.make[Chain,1]",
            Ok(vec![chain(&[7])]),
        ),
        (
            vec![text(b"a"), chain(&[1]), seq_of(named("Tree"), vec![leaf()])],
            "prim:node.make[Pair(Text,@Tree),0]",
            Ok(vec![pack(b"a", &[1], vec![leaf()])]),
        ),
        (vec![leaf()], "prim:node.case[Tree]", Ok(vec![int(0)])),
        (
            vec![two(leaf(), leaf())],
            "prim:node.case[Tree]",
            Ok(vec![int(2)]),
        ),
        (
            vec![pack(b"", &[], vec![])],
            "prim:node.case[Pair(Text,@Tree)]",
            Ok(vec![int(0)]),
        ),
        (
            vec![chain(&[4, 5])],
            "prim:node.get[Chain,1,0]",
            Ok(vec![int(4)]),
        ),
        (
            vec![chain(&[4, 5])],
            "dup prim:node.get[Chain,1,1]",
            Ok(vec![chain(&[4, 5]), chain(&[5])]),
        ),
        // Another case than the key's.
        (vec![chain(&[])], "prim:node.get[Chain,1,0]", fault()),
        (vec![leaf()], "prim:node.get[Tree,2,0]", fault()),
        (vec![many(1, vec![])], "prim:node.get[Tree,2,0]", fault()),
        (
            vec![chain(&[4, 5]), int(9)],
            "prim:node.put[Chain,1,0]",
            Ok(vec![chain(&[9, 5])]),
        ),
        (
            vec![two(leaf(), many(1, vec![])), leaf()],
            "prim:node.put[Tree,2,1]",
            Ok(vec![two(leaf(), leaf())]),
        ),
        (
            vec![chain(&[]), int(9)],
            "prim:node.put[Chain,1,0]",
            fault(),
        ),
        (
            vec![many(1, vec![]), leaf()],
            "prim:node.put[Tree,2,0]",
            fault(),
        ),
        (
            vec![chain(&[1, 2]), chain(&[1, 2])],
            "prim:eq[@Chain]",
            Ok(vec![Value::Bool(true)]),
        ),
        // Equal but for the case, the last item, and an item more.
        (
            vec![chain(&[]), chain(&[1])],
            "prim:eq[@Chain]",
            Ok(vec![Value::Bool(false)]),
        ),
        (
            vec![chain(&[1, 2]), chain(&[1, 3])],
            "prim:eq[@Chain]",
            Ok(vec![Value::Bool(false)]),
        ),
        (
            vec![many(1, vec![leaf(), leaf()]), many(1, vec![leaf()])],
            "prim:eq[@Tree]",
            Ok(vec![Value::Bool(false)]),
        ),
        (
            vec![seq_of(named("Chain"), vec![chain(&[1])]), chain(&[2])],
            "prim:seq.push[@Chain] pushi:1 prim:seq.at[@Chain]",
            Ok(vec![chain(&[2])]),
        ),
        // A value of another declared type, and a field of another type.
        (
            vec![chain(&[])],
            "prim:node.case[Tree]",
            Err(VmError::TypeFault),
        ),
        (
            vec![chain(&[1]), chain(&[1])],
            "prim:node.put[Chain,1,0]",
            Err(VmError::TypeFault),
        ),
        (
            vec![chain(&[]), int(1)],
            "prim:node.make[Chain,1]",
            Err(VmError::TypeFault),
        ),
        (
            vec![int(1)],
            "prim:node.make[Chain,1]",
            Err(VmError::StackFault),
        ),
    ];
    for (operands, code, expected) in cases {
        assert_eq!(run_nodes(&operands, code), expected, "{operands:?} {code}");
    }
}

/// A key is a primitive only at a type, a case and a field that is declared.
#[test]
fn a_key_of_what_is_not_declared_is_unknown() {
    for spelling in [
        "node.make[Missing,0]",
        "node.make[Tree,3]",
        "node.make[Tree,4294967295]",
        "node.get[Tree,0,0]",
        "node.get[Tree,2,2]",
        "node.put[Chain,1,2]",
        "node.case[Missing]",
        "node.case[Pair(Text,Int)]",
        "eq[@Missing]",
        "eq[Seq(Seq(@Missing))]",
        "seq.empty[@Missing]",
    ] {
        assert_eq!(
            run_nodes(&[], &format!("prim:{spelling}")),
            Err(VmError::UnknownPrimitive(key(spelling))),
            "{spelling}"
        );
    }
}

/// Changing one holder of a node changes no other, and copies no more than its
/// fields.
#[test]
fn a_change_does_not_show_through_a_shared_node() {
    for (code, stack, expected, copied) in [
        // Held once: in place.
        (
            "pushi:9 prim:node.put[Chain,1,0]",
            vec![chain(&[1, 2])],
            vec![chain(&[9, 2])],
            0,
        ),
        (
            "dup pushi:9 prim:node.put[Chain,1,0]",
            vec![chain(&[1, 2])],
            vec![chain(&[1, 2]), chain(&[9, 2])],
            2 * 16,
        ),
        // The tail is held by the list too.
        (
            "dup prim:node.get[Chain,1,1] pushi:9 prim:node.put[Chain,1,0]",
            vec![chain(&[1, 2])],
            vec![chain(&[1, 2]), chain(&[9])],
            2 * 16,
        ),
        // The list is gone once its tail is taken, so nothing is copied.
        (
            "prim:node.get[Chain,1,1] pushi:9 prim:node.put[Chain,1,0]",
            vec![chain(&[1, 2])],
            vec![chain(&[9])],
            0,
        ),
        // One tree in both fields, then one of the two changed.
        (
            "dup prim:node.make[Tree,2] dup prim:node.get[Tree,2,0] \
             pushi:5 prim:node.put[Tree,1,0]",
            vec![many(1, vec![])],
            vec![two(many(1, vec![]), many(1, vec![])), many(5, vec![])],
            2 * 16,
        ),
    ] {
        assert_eq!(run_nodes(&stack, code), Ok(expected.clone()), "{code}");
        let image = node_image(&[("main", code)]);
        let program = ProductionProgram::load(&image, &default_registry()).expect("loads");
        let run = |mutant| {
            let limits = ProductionLimits::default();
            program.run_configured("main", stack.clone(), limits, None, mutant)
        };
        assert_eq!(run(None).copied_bytes, copied, "{code}");
        // The planted bug: a write that shows in the other holders.
        let leaked = run(Some(ProductionMutant::WriteThrough(CopySite::Stack)));
        assert_eq!(leaked.stack == expected, copied == 0, "{code}");
    }
}

/// Declarations that break one rule each: the list of `Decls.refused` in
/// `src/interpreter/Firth/Data.lean`, in its order.
fn refused_declarations() -> Vec<(Vec<TypeDecl>, DeclarationFault)> {
    use DeclarationFault as Fault;
    let one = |name: &str| declare(&[(name, &[("pack", &[])])]);
    let field =
        |name: &str, data_type: DataType| declare(&[("R", &[("pack", &[(name, data_type)])])]);
    let deep = (0..33).fold(DataType::Int, |element, _| DataType::Seq(Arc::new(element)));
    let twice = [("x", DataType::Int), ("x", DataType::Bool)];
    // Its own name nests 32 deep, so in a sequence it is a level too deep.
    let deep_name = format!("Box({}Int{})", "Seq(".repeat(31), ")".repeat(31));
    let in_seq = DataType::Seq(Arc::new(named(&deep_name)));
    let long = "a".repeat(MAX_NAME_BYTES + 1);
    vec![
        ([one("R"), one("R")].concat(), Fault::RepeatedType),
        (one("Int"), Fault::TypeName),
        (one("World"), Fault::TypeName),
        (one("@R"), Fault::TypeName),
        (one("Pair(Int, Int)"), Fault::TypeName),
        (one("Pair(World)"), Fault::TypeName),
        (declare(&[("R", &[])]), Fault::NoCase),
        (
            declare(&[("R", &[("a", &[]), ("a", &[])])]),
            Fault::RepeatedCase,
        ),
        (declare(&[("R", &[("a.b", &[])])]), Fault::CaseName),
        (declare(&[("R", &[("", &[])])]), Fault::CaseName),
        (declare(&[("R", &[("a", &twice)])]), Fault::RepeatedField),
        (field("0", DataType::Int), Fault::FieldName),
        (field("x", deep), Fault::DeepType),
        (
            [one(&deep_name), field("x", in_seq)].concat(),
            Fault::DeepType,
        ),
        (one(&long), Fault::LongName),
        (declare(&[("R", &[(&long, &[])])]), Fault::LongName),
        (field(&long, DataType::Int), Fault::LongName),
        (field("x", named("S")), Fault::UndeclaredType),
        (
            field("x", DataType::Seq(Arc::new(named("World")))),
            Fault::UndeclaredType,
        ),
    ]
}

fn types_json(types: &[TypeDecl]) -> String {
    let field = |(name, data_type): &(String, DataType)| {
        format!(r#"{{"name":"{name}","type":"{data_type}"}}"#)
    };
    let case = |case: &CaseDecl| {
        let fields: Vec<_> = case.fields.iter().map(field).collect();
        format!(
            r#"{{"name":"{}","fields":[{}]}}"#,
            case.name,
            fields.join(",")
        )
    };
    let decl = |decl: &TypeDecl| {
        let cases: Vec<_> = decl.cases.iter().map(case).collect();
        format!(
            r#"{{"name":"{}","cases":[{}]}}"#,
            decl.name,
            cases.join(",")
        )
    };
    format!("[{}]", types.iter().map(decl).collect::<Vec<_>>().join(","))
}

#[test]
fn declarations_that_break_a_rule_are_refused() {
    for (types, fault) in refused_declarations() {
        assert_eq!(Declarations::new(types.clone()), Err(fault), "{types:?}");
        // In an image, whose digests agree.
        let words = vec![word("main", vec![])];
        let image = seal_image_with_types(1, Declarations(types.clone()), words);
        assert_eq!(
            decode(&encode_image(&image)),
            Err(VmError::InvalidDeclarations(fault)),
            "{types:?}"
        );
        // In a request, where a type too deep for a key and a sequence of
        // `World` have no spelling.
        let program = parse_json(&format!(r#"{{"types":{}}}"#, types_json(&types))).expect("JSON");
        let error = adapter_types(&program).expect_err("refused");
        assert_eq!(error.code, "invalid-request");
        let spelled = types
            .iter()
            .flat_map(|decl| &decl.cases)
            .flat_map(|case| &case.fields)
            .all(|(_, kind)| PrimKey::Eq(kind.clone()).spelling().is_some());
        let shown = if spelled {
            format!("{fault:?}")
        } else {
            String::from("not the spelling of a type")
        };
        assert!(error.message.contains(&shown), "{}", error.message);
    }
    let none = parse_json(r#"{"types":[]}"#).expect("JSON");
    assert!(adapter_types(&none).is_err());
}

/// The longest names there can be, one of them that of a generic type of 1024 parts, and the deepest type of a field.
#[test]
fn declarations_at_the_bounds_are_accepted() {
    let argument = format!("@{}", "a".repeat(62));
    let generic = format!("T({}{argument})", format!("{argument},").repeat(1022));
    assert!(generic.len() <= MAX_NAME_BYTES);
    let longest = "a".repeat(MAX_NAME_BYTES);
    let deepest = format!("Box({}Int{})", "Seq(".repeat(30), ")".repeat(30));
    let in_seq = DataType::Seq(Arc::new(named(&deepest)));
    let types = Declarations::new(declare(&[
        (&generic, &[("pack", &[])]),
        (&longest, &[(&longest, &[(&longest, in_seq)])]),
        (&deepest, &[("pack", &[])]),
    ]))
    .expect("well formed");
    let image = seal_image_with_types(1, types, vec![word("main", vec![])]);
    assert!(decode(&encode_image(&image)) == Ok(image));
}

/// The type of a literal counts the parentheses in a declared name too.
#[test]
fn the_type_of_a_literal_is_held_to_its_nesting() {
    let name = format!("Box({}Int{})", "Seq(".repeat(20), ")".repeat(20));
    let types = Declarations::new(declare(&[(&name, &[("pack", &[])])])).expect("well formed");
    // The name nests 21 deep and a type 33.
    for (levels, read) in [(12, Ok(())), (13, Err(VmError::NestingLimit))] {
        let seq = |data_type, _| DataType::Seq(Arc::new(data_type));
        let element = (1..levels).fold(named(&name), seq);
        let value = seq_of(element, vec![]);
        let image = seal_image_with_types(1, types.clone(), vec![word("main", vec![push(value)])]);
        assert_eq!(decode(&encode_image(&image)).map(|_| ()), read, "{levels}");
    }
}

/// The bytes of the section, and the order of the types: an image and the
/// target program of a request have one.
#[test]
fn the_types_of_an_image_are_in_order() {
    let section = |types: &Declarations| {
        let mut bytes = Vec::new();
        types.encode(&mut bytes);
        let mut size = 0;
        types.measure(&mut size).expect("small");
        assert_eq!(size, bytes.len());
        let mut reader = Reader::new(&bytes);
        assert_eq!(Declarations::decode(&mut reader), Ok(types.clone()));
        bytes
    };
    // `canonicalTypes` in the compiler gives the same bytes for this one
    // (`FirthCompilerTest`).
    let record = Declarations::new(declare(&[("R", &[("pack", &[("x", DataType::Int)])])]));
    assert_eq!(
        section(&record.expect("well formed")),
        b"\x01\x01R\x01\x04pack\x01\x01x\x00"
    );
    let ab = declare(&[("A", &[("a", &[])]), ("B", &[("b", &[("x", named("A"))])])]);
    let ba: Vec<_> = ab.iter().rev().cloned().collect();
    let sorted = Declarations::new(ba.clone()).expect("well formed");
    let request = |types: &[TypeDecl]| {
        let program = format!(r#"{{"types":{}}}"#, types_json(types));
        adapter_types(&parse_json(&program).expect("JSON"))
    };
    assert_eq!(request(&ab).ok().as_ref(), Some(&sorted));
    let error = request(&ba).expect_err("not in order");
    assert!(error.message.contains("UnsortedTypes"), "{}", error.message);
    assert_eq!(sorted, Declarations(ab));
    assert_eq!(
        section(&sorted),
        b"\x02\x01A\x01\x01a\x00\x01B\x01\x01b\x01\x01x\x05\x01A"
    );
    let image = seal_image_with_types(1, Declarations(ba), vec![word("main", vec![])]);
    let unsorted = VmError::InvalidDeclarations(DeclarationFault::UnsortedTypes);
    assert_eq!(decode(&encode_image(&image)), Err(unsorted));
}

/// The image digest covers the types, and the dictionary digest does not.
#[test]
fn the_image_digest_covers_the_types() {
    let image = node_image(&[("main", "prim:node.make[Tree,0]")]);
    let other = seal_image(1, image.words.clone());
    assert_eq!(image.dictionary_digest, other.dictionary_digest);
    assert_ne!(image.image_digest, other.image_digest);
    let swapped = Image {
        types: NO_TYPES.clone(),
        ..image
    };
    assert_eq!(validate_image(&swapped), Err(VmError::InvalidDigest));
    assert_eq!(decode(&encode_image(&swapped)), Err(VmError::InvalidDigest));
}

/// A count or a length that the bytes do not bear out is refused before
/// anything is reserved for it. The types come before any digest is checked.
#[test]
fn a_false_count_of_types_reserves_nothing() {
    let mut huge = Vec::new();
    put_unsigned(&mut huge, 1 << 60);
    let cut = |parts: &[&[u8]]| {
        let mut bytes = vec![1, 1, GAMMA_VERSION as u8];
        bytes.extend(parts.concat());
        bytes
    };
    for bytes in [
        cut(&[&huge]),
        cut(&[b"\x01\x01R", &huge]),
        cut(&[b"\x01\x01R\x01\x04pack", &huge]),
        // As many as there are bytes left, but none of them complete.
        cut(&[b"\x01\x01R\x01\x04pack\x02\x01x"]),
    ] {
        assert_eq!(decode(&bytes), Err(VmError::Truncated), "{bytes:?}");
    }
    let long_name = cut(&[b"\x01", &huge]);
    assert_eq!(decode(&long_name), Err(VmError::LengthLimit));
}

/// The largest declarations an image has room for are checked in time.
#[test]
fn large_declarations_are_checked_in_time() {
    let fields = (0..60_000)
        .map(|index| (format!("f{index}"), named("R")))
        .collect();
    let mut wide = declare(&[("R", &[("pack", &[])])]);
    wide[0].cases[0].fields = fields;
    let tall: Vec<_> = (0..60_000)
        .map(|index| TypeDecl {
            name: format!("T{index}"),
            cases: declare(&[("", &[("a", &[("x", named("T0"))])])])
                .remove(0)
                .cases,
        })
        .collect();
    for types in [wide, tall] {
        let types = Declarations::new(types).expect("well formed");
        let image = seal_image_with_types(1, types, vec![word("main", vec![])]);
        assert!(decode(&encode_image(&image)) == Ok(image));
    }
}

/// As many different keys as an image has room for are compiled in time, and
/// so is a great number of values of a type with the longest name.
#[test]
fn many_keys_and_long_names_load_in_time() {
    let fields = (0..20_000).map(|index| (format!("f{index}"), DataType::Int));
    let mut types = declare(&[("R", &[("pack", &[])])]);
    types[0].cases[0].fields = fields.collect();
    let types = Declarations::new(types).expect("well formed");
    let get = |field| PrimKey::Node(NodeOp::Get(field), String::from("R"), 0);
    let gets = |code: u32| (0..4000).map(move |index| 4000 * code + index);
    let words = (0..5).map(|index| {
        let code =
            gets(index).map(|field| instruction(Op::Prim, Some(Operand::Primitive(get(field)))));
        word(&format!("w{index}"), code.collect())
    });
    let image = seal_image_with_types(1, types, words.collect());
    let program = ProductionProgram::load(&image, &default_registry()).expect("loads");
    assert_eq!(program.code.prims.len(), 20_000);
    assert_eq!(program.code.prim_index.len(), 20_000);

    let long = "a".repeat(MAX_NAME_BYTES);
    let types = Declarations::new(declare(&[(&long, &[("pack", &[])])])).expect("well formed");
    let data_type = named(&long);
    let DataType::Named(name) = &data_type else {
        panic!("a declared type")
    };
    let mut known = KnownTypes::new(&types);
    for _ in 0..3 {
        assert!(known.fields(name, 0).is_some_and(<[_]>::is_empty));
        assert!(known.fields(name, 1).is_none());
    }
    // One search for the name, however many values have it.
    assert_eq!(known.found.len(), 1);
}

#[test]
fn nodes_have_the_specified_encoding_and_json() {
    let types = node_types();
    for (value, bytes, json) in [
        (
            leaf(),
            &b"\x06\x05\x04Tree\x00"[..],
            r#"{"type":"node","name":"Tree","value":{"leaf":{}}}"#,
        ),
        (
            chain(&[1, -1]),
            b"\x06\x05\x05Chain\x01\x02\x01\x01\x00",
            r#"{"type":"node","name":"Chain","value":{"link":{"head":1,"tail":{"link":{"head":-1,"tail":{"end":{}}}}}}}"#,
        ),
        // One case has no member of its own.
        (
            pack(b"a", &[], vec![two(leaf(), leaf()), many(3, vec![leaf()])]),
            b"\x06\x05\x10Pair(Text,@Tree)\x00\x01a\x00\x02\x02\x00\x00\x01\x06\x01\x00",
            r#"{"type":"node","name":"Pair(Text,@Tree)","value":{"name":"a","chain":{"end":{}},"trees":[{"two":{"left":{"leaf":{}},"right":{"leaf":{}}}},{"many":{"label":3,"kids":[{"leaf":{}}]}}]}}"#,
        ),
        (
            seq_of(named("Chain"), vec![chain(&[]), chain(&[2])]),
            b"\x06\x04\x05\x05Chain\x02\x00\x01\x04\x00",
            r#"{"type":"seq","element":"@Chain","value":[{"end":{}},{"link":{"head":2,"tail":{"end":{}}}}]}"#,
        ),
        (
            seq_of(named("Tree"), vec![]),
            b"\x06\x04\x05\x04Tree\x00",
            r#"{"type":"seq","element":"@Tree","value":[]}"#,
        ),
    ] {
        assert_eq!(encoded(&value), bytes, "{json}");
        let mut size = 0;
        measure_value(&value, &types, 0, &mut size).expect("small");
        assert_eq!(size, bytes.len(), "{json}");
        let mut reader = Reader::new(bytes);
        assert_eq!(decode_literal(&mut reader, &types), Ok(value.clone()));
        assert!(reader.remaining().is_empty());
        assert_eq!(
            decode_literal(&mut Reader::new(bytes), &NO_TYPES),
            Err(VmError::InvalidLiteralEncoding)
        );
        let whole = format!(r#"{{"kind":"literal","literal":{json}}}"#);
        let whole = parse_json(&whole).expect("JSON");
        assert_eq!(rendered_value(&value, &types), whole);
        assert!(adapter_operand_value(&whole, &NO_TYPES, "value", 0).is_err());
        let read = adapter_operand_value(&whole, &types, "value", 0).ok();
        assert_eq!(read, Some(value));
    }
}

#[test]
fn malformed_nodes_are_refused() {
    let types = node_types();
    let invalid = || VmError::InvalidLiteralEncoding;
    for (bytes, error) in [
        // A case the type does not have, and one past every number.
        (&b"\x06\x05\x05Chain\x02"[..], invalid()),
        (b"\x06\x05\x05Chain\x80\x80\x80\x80\x10", invalid()),
        // A type that is not declared, or not a name.
        (b"\x06\x05\x05Chaim\x00", invalid()),
        (b"\x06\x05\x00\x00", invalid()),
        (b"\x06\x05\x01\xff\x00", VmError::InvalidUtf8),
        // A field missing, and one short.
        (b"\x06\x05\x05Chain\x01\x02", VmError::Truncated),
        (b"\x06\x05\x04Tree\x01\x02\x05\x00", VmError::Truncated),
    ] {
        let read = decode_literal(&mut Reader::new(bytes), &types);
        assert_eq!(read, Err(error), "{bytes:?}");
    }
    for json in [
        // Not one case, no case of the type, or the fields without their case.
        r#"{"type":"node","name":"Chain","value":{}}"#,
        r#"{"type":"node","name":"Chain","value":{"end":{},"link":{}}}"#,
        r#"{"type":"node","name":"Chain","value":{"last":{}}}"#,
        r#"{"type":"node","name":"Chain","value":{"head":1,"tail":{"end":{}}}}"#,
        r#"{"type":"node","name":"Chain","value":"end"}"#,
        // A field missing, one more, and one of another type.
        r#"{"type":"node","name":"Chain","value":{"link":{"head":1}}}"#,
        r#"{"type":"node","name":"Chain","value":{"end":{"head":1}}}"#,
        r#"{"type":"node","name":"Chain","value":{"link":{"head":1,"last":{"end":{}}}}}"#,
        r#"{"type":"node","name":"Chain","value":{"link":{"head":true,"tail":{"end":{}}}}}"#,
        r#"{"type":"node","name":"Chain","value":{"end":[]}}"#,
        r#"{"type":"node","name":"Missing","value":{}}"#,
        r#"{"type":"node","name":"@Chain","value":{"end":{}}}"#,
        r#"{"type":"node","name":"Int","value":1}"#,
        r#"{"type":"node","value":{"end":{}}}"#,
        r#"{"type":"node","name":"Chain","element":"Int","value":{"end":{}}}"#,
    ] {
        let parsed = parse_json(json).expect("JSON");
        let error = adapter_literal(&parsed, &types, "value").expect_err(json);
        assert_eq!(error.code, "invalid-request", "{json}");
    }
    // What a caller of the library can build and no decoder makes.
    let chains = seq_of(named("Chain"), vec![]);
    for value in [
        node("Chain", 2, vec![]),
        node("Chain", 0, vec![Value::Int(1)]),
        node("Chain", 1, vec![Value::Int(1)]),
        node("Chain", 1, vec![Value::Int(1), leaf()]),
        node("Missing", 0, vec![]),
        two(leaf(), node("Tree", 9, vec![])),
        many(1, vec![leaf(), chain(&[])]),
        node("Tree", 1, vec![Value::Int(1), chains]),
        node("Chain", 1, vec![Value::Int(1), Value::World]),
        seq_of(named("Tree"), vec![Value::Bytes(vec![])]),
    ] {
        assert_eq!(check_data(&value, &types, None), Err(invalid()));
        let run = run_nodes(core::slice::from_ref(&value), "drop");
        assert_eq!(run, Err(invalid()), "{value:?}");
        let words = vec![word("main", vec![push(value)])];
        let image = seal_image_with_types(1, types.clone(), words);
        assert_eq!(validate_image(&image), Err(invalid()));
    }
}

#[test]
fn word_types_name_declared_types() {
    let types = node_types();
    for valid in [
        "(forallρ;ρ,a:@Chain^many--ρ,b:Seq(@Tree)^many)",
        "(--p:@Pair(Text,@Tree)^many,n:Int^many)",
        "(forallρ;ρ--q:[ρ,t:@Tree^many--ρ]^many)",
        // A usage left out.
        "(a:@Chain--b:@Chain)",
        "(a:Seq(Text)--)",
        "(w:World^linear--w:World^linear)",
    ] {
        assert!(is_canonical_word_type(valid, &types), "{valid}");
    }
    for invalid in [
        "(--a:@Missing^many)",
        "(--a:Seq(@Missing)^many)",
        "(--a:Chain^many)",
        "(--a:Bytes^many)",
        "(--a:SeqInt^many)",
        "(--a:Seq(Int^many)",
        "(--a:Seq(World)^many)",
        "(--a:@Pair(Text, @Tree)^many)",
        "(--a:@^many)",
    ] {
        assert!(!is_canonical_word_type(invalid, &types), "{invalid}");
    }
    let deep = |depth: usize| format!("(--a:{}Int{})", "Seq(".repeat(depth), ")".repeat(depth));
    assert!(is_canonical_word_type(&deep(MAX_NESTING), &types));
    for depth in [MAX_NESTING + 1, 100_000] {
        assert!(!is_canonical_word_type(&deep(depth), &types));
    }
    let mut makes_chain = word("main", vec![]);
    makes_chain.erased_word_type = String::from("(--a:@Chain^many)");
    let image = seal_image(1, vec![makes_chain.clone()]);
    assert_eq!(decode(&encode_image(&image)), Err(VmError::InvalidWordType));
    let image = seal_image_with_types(1, types, vec![makes_chain]);
    assert_eq!(decode(&encode_image(&image)), Ok(image));
}

/// Makes a list of as many nodes as the integer on the stack, in a loop: `make`
/// puts the empty list under the count, and `more` adds a node and calls
/// itself.
const MAKE: (&str, &str) = ("make", "prim:node.make[Chain,0] swap word:more");
const MORE: (&str, &str) = (
    "more",
    "dup pushi:0 prim:cmp.gt \
     { dup pushi:1 prim:int.sub roll:2 roll:2 swap prim:node.make[Chain,1] swap word:more } \
     { drop } if",
);

/// A list of a million nodes, on a small native stack: made by a program,
/// copied, compared, dropped, checked, encoded, and rendered in both forms.
/// Its encoding and its JSON are compared with ones made here in a loop.
#[test]
fn a_list_of_a_million_nodes_takes_no_native_stack() {
    const COUNT: i64 = 1_000_000;
    on_stack_of(512, || {
        let image = node_image(&[MAKE, MORE]);
        let types = &image.types;
        let program = ProductionProgram::load(&image, &default_registry()).expect("loads");
        let make = |count| {
            let stack = vec![Value::Int(count)];
            let mut report = program.run("make", stack, ProductionLimits::default());
            assert_eq!(report.status, ProductionStatus::Complete);
            assert_eq!(report.copied_bytes, 0);
            report.stack.pop().expect("a list")
        };
        assert_eq!(make(3), chain(&[1, 2, 3]));
        let list = make(COUNT);
        // One that shares nothing with it, and one that differs at its end.
        assert!(list == make(COUNT));
        assert!(list.clone() == list);
        assert!(list != make(COUNT - 1));

        assert_eq!(check_data(&list, types, None), Ok(()));
        let deep = check_data(&list, types, Some(&mut 0));
        assert_eq!(deep, Err(VmError::NestingLimit));

        let mut bytes = Vec::new();
        assert!(put_typed_data(&mut bytes, &list, usize::MAX));
        let mut expected = b"\x05\x05Chain".to_vec();
        for head in 1..=COUNT {
            expected.push(1);
            put_signed(&mut expected, head);
        }
        expected.push(0);
        assert!(bytes == expected);
        let read = read_typed_data(&mut Reader::new(&bytes), types);
        assert_eq!(read, Err(VmError::NestingLimit));

        let mut json = String::new();
        assert!(write_data(&mut json, &list, types, usize::MAX));
        let mut expected = String::new();
        for head in 1..=COUNT {
            expected.push_str(&format!(r#"{{"link":{{"head":{head},"tail":"#));
        }
        expected.push_str(r#"{"end":{}}"#);
        expected.push_str(&"}}".repeat(COUNT as usize));
        assert!(json == expected);
        let shown = render_conformance_stack(core::slice::from_ref(&list), &default_registry());
        assert!(shown.strip_prefix("data:") == Some(&render_hex(&bytes)));
        assert_eq!(format!("{list:?}"), "Node(Node(Chain case 1, 2 fields))");
    });
}

/// The same inside a run: the list is compared with another, copied and
/// dropped by instructions, alone, in a sequence and as a capture.
#[test]
fn a_program_uses_a_list_of_a_million_nodes() {
    on_stack_of(512, || {
        let main = "dup word:make swap word:make \
                    pick:1 pick:1 prim:eq[@Chain] roll:2 quote drop \
                    swap prim:seq.empty[@Chain] swap prim:seq.push[@Chain] drop";
        let report = execute_production(
            &node_image(&[("main", main), MAKE, MORE]),
            "main",
            vec![Value::Int(1_000_000)],
            &default_registry(),
            ProductionLimits::default(),
        );
        assert_eq!(report.status, ProductionStatus::Complete);
        assert_eq!(report.stack, [Value::Bool(true)]);
        assert_eq!(report.copied_bytes, 0);
    });
}

/// As long a list as the fuel of the conformance executor allows, which
/// checks the production executor too: made, compared, and on the stack of a
/// fault. The trace holds the stack of every step.
#[test]
fn the_conformance_executor_holds_a_deep_list() {
    let outcome = on_stack_of(4096, || {
        let main = "word:make dup prim:eq[@Chain] drop \
                    prim:node.make[Chain,0] pushi:1 prim:node.put[Chain,1,0]";
        execute_diagnostic_with_stack(
            &node_image(&[("main", main), MAKE, MORE]),
            vec![Value::Int(60_000)],
            MAX_FUEL,
            &default_registry(),
        )
    });
    let ExecutionOutcome::Trap(trap) = outcome else {
        panic!("the last instruction faults")
    };
    assert_eq!(trap.code, "primitive-fault");
    assert_eq!(trap.stack, [node("Chain", 0, vec![]), Value::Int(1)]);
}

/// A tree that holds one tree twice, `depth` times over: `depth` nodes that
/// stand for 2^depth leaves.
fn doubled(depth: usize) -> Value {
    (0..depth).fold(leaf(), |tree, _| two(tree.clone(), tree))
}

/// The same tree with its parts held twice at every other level only, and
/// equal parts made one by one at the others.
fn doubled_at(offset: usize, depth: usize) -> Value {
    (0..depth).fold(leaf(), |tree, level| {
        let other = match &tree {
            Value::Node(own) if (level + offset).is_multiple_of(2) => {
                node(own.name(), own.case(), own.fields().to_vec())
            }
            tree => tree.clone(),
        };
        two(tree, other)
    })
}

/// A value that holds one part many times is never written out whole by the
/// executors, and a form that must be stops at its limit.
#[test]
fn a_part_held_many_times_is_not_multiplied() {
    let double = "dup prim:node.make[Tree,2] ".repeat(100);
    let image = node_image(&[(
        "main",
        &format!(
            "prim:node.make[Tree,0] {double} prim:node.make[Tree,0] {double} \
             pick:1 prim:eq[@Tree]"
        ),
    )]);
    // On both executors, with every step in the trace.
    let report = execute_report(&image, DEFAULT_FUEL).expect("runs");
    let [tree, equal] = report.stack.as_slice() else {
        panic!("two values")
    };
    assert_eq!(*equal, Value::Bool(true));
    assert!(*tree == doubled(100));
    assert!(*tree != two(doubled(98), doubled(99)));
    // No pair of nodes here has both held twice.
    assert!(doubled_at(0, 60) == doubled_at(1, 60));

    assert_eq!(check_data(tree, &image.types, None), Ok(()));
    let run = run_nodes(&[doubled(40)], "drop");
    assert_eq!(run, Err(VmError::LengthLimit));
    let registry = default_registry();
    let rendering = Rendering::new(&registry, &image.types, MAX_RESPONSE_BYTES);
    value_json(tree, &rendering);
    assert_eq!(rendering.left.get(), None);
    let shown = render_conformance_stack(core::slice::from_ref(tree), &registry);
    assert_eq!(shown, "data:too-large");
}

/// The same through sequences, whose items the conformance executor holds as
/// they are: each level pushes one tree twice into a sequence and makes a tree
/// of it, or puts one sequence twice into the next.
#[test]
fn a_part_held_many_times_in_sequences_is_not_multiplied() {
    let tree = "dup prim:seq.empty[@Tree] swap prim:seq.push[@Tree] \
                swap prim:seq.push[@Tree] pushi:0 swap prim:node.make[Tree,1] "
        .repeat(60);
    let main = format!(
        "prim:node.make[Tree,0] {tree} prim:node.make[Tree,0] {tree} \
         dup prim:seq.empty[@Tree] swap prim:seq.push[@Tree] dup prim:seq.concat[@Tree] \
         pushi:1 pushi:2 prim:seq.slice[@Tree] pushi:0 pick:2 prim:seq.set[@Tree] \
         pushi:0 prim:seq.at[@Tree] swap drop prim:eq[@Tree]"
    );
    let stack = run_nodes(&[], &main);
    assert_eq!(stack, Ok(vec![Value::Bool(true)]));

    // Sequences of sequences, as deep as a type goes.
    let mut main = String::from("prim:seq.empty[Int] ");
    let mut element = String::from("Seq(Int)");
    for _ in 0..MAX_NESTING - 1 {
        main.push_str(&format!(
            "dup prim:seq.empty[{element}] swap prim:seq.push[{element}] \
             swap prim:seq.push[{element}] "
        ));
        element = format!("Seq({element})");
    }
    main.push_str("dup prim:seq.len[");
    main.push_str(&element["Seq(".len()..element.len() - 1]);
    main.push_str("] swap drop");
    assert_eq!(run_nodes(&[], &main), Ok(vec![Value::Int(2)]));
}

/// `request` for a program that declares the types of `node_types`.
fn with_types(request: &str) -> String {
    let types = types_json(&node_types().0);
    let typed = request.replacen(r#""entry":"#, &format!(r#""types":{types},"entry":"#), 1);
    assert_ne!(typed, request);
    typed
}

/// The adapter refuses to answer with a value like that, and does not run out
/// of memory.
#[test]
fn a_response_too_large_is_an_error() {
    let make = |case: u32| format!(r#"{{"op":"prim","primitive":"node.make[Tree,{case}]"}}"#);
    let doubling = format!(r#",{{"op":"dup"}},{}"#, make(2)).repeat(60);
    let request = |code: &str| with_types(&adapter_request("main", code, 1000));
    let error = vm_run(&request(&format!("[{}{doubling}]", make(0)))).expect_err("too large");
    assert_eq!(error.code, "output-too-large");
    // The same request for one tree is answered.
    let response = response_of(&request(&format!("[{}]", make(0))));
    let Some(Json::Array(stack)) = response.member("stack") else {
        panic!("stack is an array")
    };
    assert_eq!(stack[0], rendered_value(&leaf(), &node_types()));
}

/// Every byte of a response counts, not those of values alone: here the name
/// of a type, which each value on the stack of each step repeats, and here the
/// names of the words in the trace.
#[test]
fn the_names_in_a_response_count() {
    let long = "a".repeat(60_000);
    let types = declare(&[(&long, &[("pack", &[])])]);
    let make = format!(r#"{{"op":"prim","primitive":"node.make[{long},0]"}}"#);
    let request = |dups: usize| {
        let code = format!("[{make}{}]", r#",{"op":"dup"}"#.repeat(dups));
        let types = types_json(&types);
        adapter_request("main", &code, 1000).replacen(
            r#""entry":"#,
            &format!(r#""types":{types},"entry":"#),
            1,
        )
    };
    let answer = vm_run(&request(30)).expect("small enough");
    // 1 value after the first step, 2 after the second, and so on, and those
    // left at the end.
    assert!(answer.len() > 60_000 * (30 * 31 / 2 + 31));
    assert!(answer.len() <= MAX_RESPONSE_BYTES);
    for dups in [60, 900] {
        let error = vm_run(&request(dups)).expect_err("too large");
        assert_eq!(error.code, "output-too-large");
    }

    let entry = "b".repeat(300_000);
    let run = |dups: usize| {
        let code = format!(
            r#"[{{"op":"push-literal","literal":{{"kind":"int","value":1}}}}{}]"#,
            r#",{"op":"dup"}"#.repeat(dups)
        );
        vm_run(&adapter_request(&entry, &code, 1000))
    };
    assert!(run(20).is_ok());
    assert_eq!(run(900).expect_err("too large").code, "output-too-large");
}

/// What the trace copies is counted as it is recorded: a text, a packed
/// sequence and a name that no value shares. A run that copies too much is
/// refused before it has taken that memory, and one that does not is answered.
#[test]
fn a_trace_too_large_is_refused_as_it_is_recorded() {
    let bytes = |report: &ExecutionReport| {
        report
            .trace
            .iter()
            .map(TraceEvent::copied_bytes)
            .sum::<usize>()
    };
    let text = Value::text(vec![b'a'; 100_000]);
    let ints = Value::Seq(SeqValue::ints(vec![7; 50_000]));
    let bools = Value::Seq(SeqValue::bools(vec![true; 20_000]));
    let pushes = |value: &Value| Quotation {
        code: vec![push(value.clone())],
        captures: vec![],
        consumed: vec![],
    };
    let quoted = instruction(Op::PushQuote, Some(Operand::Quote(pushes(&text))));
    // Each capture is written with 14 bytes at least, and each byte with two.
    let ones = |count: usize| vec![Value::Int(1); count];
    let quote = |code: Vec<Instruction>, captures: Vec<Value>| {
        let consumed = vec![false; captures.len()];
        let quotation = Quotation {
            code,
            captures,
            consumed,
        };
        instruction(Op::PushQuote, Some(Operand::Quote(quotation)))
    };
    // 4000 captures, one of them a text of 44,000 bytes.
    let mut held = ones(3999);
    held.push(Value::text(vec![b'a'; 44_000]));
    let captures = quote(vec![], held);
    let digits = push(Value::Bytes(vec![1; 50_000]));
    let texts = push(text.clone());
    for first in [texts, push(ints), push(bools), quoted, captures, digits] {
        let run = |dups: usize| {
            let mut code = vec![first.clone()];
            code.resize(dups + 1, instruction(Op::Dup, None));
            let image = seal_image(1, vec![word("main", code)]);
            execute_report(&image, 1000).expect("runs")
        };
        // A stack of n is 100,000 n bytes at least: after 36 the trace is
        // 66,600,000, and with the next it is past 67,108,864.
        let report = run(36);
        assert_eq!(report.trace.len(), 37);
        assert!((66_600_000..67_108_864).contains(&bytes(&report)));
        let report = run(100);
        assert_eq!(report.trace.len(), 38);
        assert!(bytes(&report) > MAX_RESPONSE_BYTES);
        assert_eq!(report.stack.len(), 101);
        assert_eq!(report.cost.instructions, 101);
    }

    // The count is of bytes that are written, so it refuses no other answer.
    let literal = r#"{"kind":"literal","literal":{"type":"text","value":"TEXT"}}"#;
    let literal = literal.replace("TEXT", &"a".repeat(100_000));
    let first = format!(r#"{{"op":"push-literal","literal":{literal}}}"#);
    let run = |dups: usize| {
        let code = format!("[{first}{}]", r#",{"op":"dup"}"#.repeat(dups));
        vm_run(&adapter_request("main", &code, 1000))
    };
    let answer = run(30).expect("small enough");
    assert_eq!(
        answer.matches(&"a".repeat(100_000)).count(),
        30 * 31 / 2 + 31
    );
    assert_eq!(run(699).expect_err("too large").code, "output-too-large");

    // A word that calls itself has its name in every step, and twice in every
    // event: with the frame it runs in. 4096 events of 2 * 5000 bytes fit.
    let run = |letters: usize| {
        let name = "w".repeat(letters);
        let code = format!(r#"[{{"op":"call-word","name":"{name}"}}]"#);
        vm_run(&adapter_request(&name, &code, 20_000))
    };
    let answer = run(5000).expect("small enough");
    assert!(answer.contains(r#""trap":"fuel-exhausted""#));
    assert_eq!(run(10_000).expect_err("too large").code, "output-too-large");
    // Twice 100,000 bytes an event: the 336th passes the limit, and is the last.
    let name = "w".repeat(100_000);
    let code = vec![instruction(Op::CallWord, Some(Operand::Word(name.clone())))];
    let image = seal_image(1, vec![word(&name, code)]);
    let outcome = execute_diagnostic_entry(&image, &name, vec![], 1000, &default_registry(), None);
    let ExecutionOutcome::Trap(trap) = outcome else {
        panic!("the word calls itself for ever")
    };
    assert_eq!(trap.trace.len(), 336);

    // Many small captures, in two frames that wait while `loop` calls itself.
    // The outer has 3999 integers and a text of 1000 bytes, the inner 4000
    // integers.
    let call = |name: &str| instruction(Op::CallWord, Some(Operand::Word(name.into())));
    let run = instruction(Op::Call, None);
    let last = push(Value::Int(0));
    let inner = quote(vec![call("loop"), last.clone()], ones(4000));
    let mut held = ones(3999);
    held.push(Value::text(vec![b'a'; 1000]));
    let outer = quote(vec![inner, run.clone(), last], held);
    let words = vec![
        word("loop", vec![call("loop")]),
        word("main", vec![outer, run]),
    ];
    let image = seal_image(1, words);
    let outcome = execute_diagnostic_entry(&image, "main", vec![], 1000, &default_registry(), None);
    let ExecutionOutcome::Trap(trap) = outcome else {
        panic!("the word calls itself for ever")
    };
    let counts: Vec<_> = trap.trace.iter().map(TraceEvent::copied_bytes).collect();
    // The names; the outer quotation on the stack, with three instructions and
    // the inner one in it; its frame; the inner quotation on the stack too; and
    // both frames, at `call-word` and then in `loop`.
    let (outer, inner) = (4000 * 14 + 1000, 4000 * 14);
    let inner_quote = inner + 2 * 11 + 4;
    let start = [
        8,
        8 + outer + 3 * 11 + inner_quote,
        8 + outer,
        8 + outer + inner_quote,
        12 + outer + inner,
    ];
    assert_eq!(counts[..5], start);
    assert!(counts[5..].iter().all(|count| *count == 16 + outer + inner));
    // 396,129 bytes and 591 times 113,016 are the first sum past the limit.
    assert_eq!(counts.len(), 5 + 591);
}

/// The steps of one word share its name, and the uses of one primitive its
/// spelling, whatever runs between them.
#[test]
fn the_names_of_the_cost_steps_are_shared() {
    let call = |name: &str| instruction(Op::CallWord, Some(Operand::Word(name.into())));
    let add = instruction(
        Op::Prim,
        Some(Operand::Primitive(
            PrimKey::parse("int.add").expect("a key"),
        )),
    );
    let words = vec![
        word(
            "main",
            vec![push(Value::Int(1)), call("next"), call("next")],
        ),
        word("next", vec![push(Value::Int(2)), add]),
    ];
    let image = seal_image(1, words);
    let report = execute_report(&image, 100).expect("runs");
    let steps = &report.cost.steps;
    let of = |name: &str| {
        steps
            .iter()
            .map(|step| &step.word)
            .filter(|word| &***word == name)
            .collect::<Vec<_>>()
    };
    for (name, count) in [("main", 3), ("next", 6)] {
        let words = of(name);
        assert_eq!(words.len(), count);
        assert!(words.iter().all(|word| Arc::ptr_eq(word, words[0])));
    }
    let primitives: Vec<_> = steps
        .iter()
        .filter_map(|step| step.primitive.as_ref())
        .collect();
    assert_eq!(primitives.len(), 2);
    assert!(Arc::ptr_eq(primitives[0], primitives[1]));
}

/// A value from outside nests as deep as `MAX_VALUE_NESTING` and no deeper, in
/// an image, on an initial stack and in a request, on a small native stack.
#[test]
fn a_value_from_outside_is_held_to_its_nesting() {
    on_stack_of(1024, || {
        // Three levels for each: two for the node and one for the sequence.
        const COUNT: usize = (MAX_VALUE_NESTING - 1) / 3;
        assert_eq!(1 + 3 * COUNT, MAX_VALUE_NESTING);
        let rose = named("Rose");
        let roses = DataType::Seq(Arc::new(rose.clone()));
        let types = declare(&[("Rose", &[("pack", &[("k", roses.clone())])])]);
        let types = Declarations::new(types).expect("well formed");
        let deepest = (0..COUNT).fold(seq_of(rose.clone(), vec![]), |kids, _| {
            seq_of(rose.clone(), vec![node("Rose", 0, vec![kids])])
        });
        // One level more, and no other difference.
        let deeper = seq_of(roses.clone(), vec![deepest.clone()]);

        let image = |value: &Value| {
            let words = vec![word("main", vec![push(value.clone())])];
            seal_image_with_types(1, types.clone(), words)
        };
        let good = image(&deepest);
        assert!(decode(&encode_image(&good)) == Ok(good));
        let too_deep = image(&deeper);
        assert_eq!(validate_image(&too_deep), Err(VmError::NestingLimit));
        assert_eq!(
            decode(&encode_image(&too_deep)).err(),
            Some(VmError::NestingLimit)
        );
        // The reader stops there itself, before the value is checked.
        for (value, data_type, read) in [
            (&deepest, &roses, None),
            (
                &deeper,
                &DataType::Seq(Arc::new(roses.clone())),
                Some(VmError::NestingLimit),
            ),
        ] {
            let mut bytes = Vec::new();
            assert!(put_typed_data(&mut bytes, value, usize::MAX));
            let mut reader = Reader::new(&bytes);
            assert!(read_data_type(&mut reader).as_ref() == Ok(data_type));
            assert_eq!(read_data(&mut reader, data_type, &types).err(), read);
        }
        let run = |value: &Value| {
            let words = vec![word("main", vec![instruction(Op::Drop, None)])];
            let image = seal_image_with_types(1, types.clone(), words);
            let stack = vec![value.clone()];
            execute_report_with_stack(&image, stack, 10, &default_registry()).err()
        };
        assert_eq!(run(&deepest), None);
        assert_eq!(run(&deeper), Some(VmError::NestingLimit));

        let roses = |outer: &str, end: &str| {
            format!(
                r#"{{"kind":"literal","literal":{{"type":"seq","element":"{outer}","value":{}{}{}{end}}}}}"#,
                if end.is_empty() { "" } else { "[" },
                r#"[{"k":"#.repeat(COUNT) + "[]",
                "}]".repeat(COUNT)
            )
        };
        let with = |program: &str, stack: &str| {
            let types = types_json(&types.0);
            let entry = format!(r#""types":{types},"entry":"#);
            vm_run(
                &nested_push_quote_request(MAX_NESTING, program)
                    .replacen(r#""entry":"#, &entry, 1)
                    .replacen(
                        r#""initial_stack":[]"#,
                        &format!(r#""initial_stack":[{stack}]"#),
                        1,
                    ),
            )
        };
        let good = roses("@Rose", "");
        let bad = roses("Seq(@Rose)", "]");
        assert_eq!(with("[]", &good).err(), None);
        let error = with("[]", &bad).expect_err("too deep");
        assert_eq!(error.code, "depth-limit");
        let message = "request.initial_stack: a value nests deeper than 100000 levels";
        assert_eq!(error.message, message);
        let literal = format!(r#"{{"op":"push-literal","literal":{bad}}}"#);
        let value = parse_json(&literal).expect("JSON");
        let error = adapter_instruction(&value, &types, "code", 0).expect_err("too deep");
        assert_eq!(
            error.message,
            "code: a value nests deeper than 100000 levels"
        );
    });
}
