// The spellings of the primitive keys. `src/interpreter/Firth/Data.lean`
// refuses the same list (`PrimKey.refusedSpellings`) and accepts the same
// shapes, with the results written by hand from the grammar there.

const REFUSED_KEYS: &[&str] = &[
    "",
    "+",
    "addInt",
    "int.Add",
    "int.add ",
    " int.add",
    "int.add[Int]",
    "int",
    "eq",
    "eq[]",
    "eq[Int",
    "eq[Int]]",
    "eq[int]",
    "eq[World]",
    "eq[Request]",
    "eq[@]",
    "eq[@Pair()]",
    "eq[@Pair(Int]",
    "eq[@Pair(Int,)]",
    "eq[@Pair(Request)]",
    "eq[Seq Int]",
    "eq[Seq()]",
    "seq.at",
    "seq.at[ Int]",
    "seq.at[Int ]",
    "seq.at[Int,Int]",
    "seq.at[Seq(World)]",
    "seq.drop[Int]",
    "seq-int.at",
    "text.eq",
    "text.len[Int]",
    "node.make[Request]",
    "node.make[@Request,0]",
    "node.make[Request,0,0]",
    "node.make[Request,00]",
    "node.make[Request,+1]",
    "node.make[Request,4294967296]",
    "node.get[Request,0]",
    "node.get[Request,0,1",
    "node.get[Request,0,01]",
    "node.get[Pair(Int, Text),0,1]",
    "node.case[Request,0]",
    "node.case[1Request]",
    "eq[@Int]",
    "eq[@Bool]",
    "eq[@Unit]",
    "eq[@Text]",
    "eq[@Seq]",
    "eq[@World]",
    "seq.at[@Seq(Int)]",
    "seq.at[Seq(@World)]",
    "eq[@Pair(@Int,Text)]",
    "node.make[Int,0]",
    "node.get[World,0,0]",
    "node.case[Seq(Int)]",
    "io.send",
    "world.make",
    "[Int]",
];

/// `eq[Seq(…Seq(Int)…)]` with `depth` parentheses.
fn nested_key(depth: usize) -> String {
    alloc::format!("eq[{}Int{}]", "Seq(".repeat(depth), ")".repeat(depth))
}

#[test]
fn every_shape_of_key_reads_back_from_its_spelling() {
    let pair = String::from("Pair(Int,Seq(Text))");
    let seq = |element| DataType::Seq(Arc::new(element));
    for (spelling, expected) in [
        ("int.add", PrimKey::Int(IntOp::Add)),
        ("cmp.ge", PrimKey::Cmp(CmpOp::Ge)),
        ("bool.not", PrimKey::Bool(BoolOp::Not)),
        ("eq[Unit]", PrimKey::Eq(DataType::Unit)),
        (
            "eq[@inv.Request]",
            PrimKey::Eq(DataType::Named(Arc::from("inv.Request"))),
        ),
        // A name that begins with a reserved one is another name.
        (
            "eq[@Integer]",
            PrimKey::Eq(DataType::Named(Arc::from("Integer"))),
        ),
        (
            "eq[@inv.Int]",
            PrimKey::Eq(DataType::Named(Arc::from("inv.Int"))),
        ),
        ("seq.at[Int]", PrimKey::Seq(SeqOp::At, DataType::Int)),
        (
            "seq.concat[Seq(Seq(Text))]",
            PrimKey::Seq(SeqOp::Concat, seq(seq(DataType::Text))),
        ),
        (
            "seq.len[Seq(@Pair(@Item,Bool))]",
            PrimKey::Seq(
                SeqOp::Len,
                seq(DataType::Named(Arc::from("Pair(@Item,Bool)"))),
            ),
        ),
        ("text.from-bytes", PrimKey::Text(TextOp::FromBytes)),
        (
            "node.make[Outcome,1]",
            PrimKey::Node(NodeOp::Make, String::from("Outcome"), 1),
        ),
        (
            "node.get[Pair(Int,Seq(Text)),0,1]",
            PrimKey::Node(NodeOp::Get(1), pair.clone(), 0),
        ),
        (
            "node.put[Pair(Int,Seq(Text)),2,4294967295]",
            PrimKey::Node(NodeOp::Put(u32::MAX), pair, 2),
        ),
        (
            "node.case[Outcome]",
            PrimKey::CaseOf(String::from("Outcome")),
        ),
        ("io.write-file", PrimKey::Io(IoOp::WriteFile)),
    ] {
        assert_eq!(PrimKey::parse(spelling), Some(expected.clone()));
        assert_eq!(expected.to_string(), spelling);
    }
    for (spelling, plain) in PLAIN_KEYS {
        assert_eq!(PrimKey::parse(spelling).as_ref(), Some(plain));
        assert_eq!(plain.to_string(), *spelling);
    }
}

#[test]
fn any_other_spelling_is_refused() {
    for spelling in REFUSED_KEYS {
        assert_eq!(PrimKey::parse(spelling), None, "{spelling:?}");
    }
    assert!(PrimKey::parse(&nested_key(32)).is_some());
    assert_eq!(PrimKey::parse(&nested_key(33)), None);
    // Deep enough to exhaust the native stack if the reader recursed first.
    assert_eq!(PrimKey::parse(&nested_key(200_000)), None);
}

/// An image whose `PRIM` operand is not a key is refused when it is decoded,
/// however its digests agree: the operand is spliced into the bytes before
/// they are sealed.
#[test]
fn an_image_with_another_spelling_is_refused() {
    let image_naming = |spelling: &str| {
        let mut code = Vec::new();
        put_unsigned(&mut code, 1);
        code.push(12);
        put_string(&mut code, spelling);
        let mut bytes = Vec::new();
        put_unsigned(&mut bytes, u64::from(FORMAT_VERSION));
        put_unsigned(&mut bytes, 1);
        put_unsigned(&mut bytes, GAMMA_VERSION);
        put_unsigned(&mut bytes, 0);
        let mut words = Vec::new();
        put_unsigned(&mut words, 1);
        put_string(&mut words, "main");
        put_string(&mut words, "(--)");
        words.extend(&code);
        words.extend(sha256(&code));
        words.extend(sha256(&[]));
        words.extend(sha256(&[]));
        put_unsigned(&mut words, 0);
        let dictionary = sha256(&words);
        bytes.extend(words);
        bytes.extend(dictionary);
        bytes.extend(sha256(&canonical_image_identity(
            FORMAT_VERSION,
            1,
            GAMMA_VERSION,
            &NO_TYPES,
            &dictionary,
        )));
        decode(&bytes)
    };
    assert!(image_naming("seq.at[Int]").is_ok());
    for spelling in ["seq.at[ Int]", "intSeqAt", "seq-int.at", ""] {
        assert_eq!(
            image_naming(spelling),
            Err(VmError::InvalidPrimitiveKey),
            "{spelling:?}"
        );
    }
}

/// An image a Rust caller builds is held to the same keys as a decoded one: a
/// key that is not what its spelling reads back as is refused, and one with a
/// type nested too deep is refused before it is rendered.
#[test]
fn an_image_built_with_a_key_that_has_no_spelling_is_refused() {
    let image_of = |key: PrimKey| {
        let code = vec![Instruction {
            op: Op::Prim,
            operand: Some(Operand::Primitive(key)),
        }];
        seal_image(
            1,
            vec![WordEntry {
                name: String::from("main"),
                erased_word_type: String::from("(--)"),
                body_digest: body_digest(&code),
                code,
                kernel_evidence_digest: evidence_digest(b"kernel"),
                refinement_evidence_digest: evidence_digest(b"refinement"),
                generation: 0,
            }],
        )
    };
    let nested =
        |depth| (0..depth).fold(DataType::Int, |element, _| DataType::Seq(Arc::new(element)));
    let named = |name: &str| DataType::Named(Arc::from(name));
    for key in [
        PrimKey::Seq(SeqOp::At, DataType::Int),
        PrimKey::Eq(nested(32)),
        PrimKey::CaseOf(String::from("Outcome")),
    ] {
        let image = image_of(key);
        assert_eq!(validate_image(&image), Ok(()));
        assert_eq!(decode(&encode_image(&image)), Ok(image));
    }
    for key in [
        PrimKey::CaseOf(String::from("x y")),
        PrimKey::CaseOf(String::new()),
        PrimKey::Eq(named("A]\n")),
        PrimKey::Eq(named("Int")),
        PrimKey::Seq(SeqOp::At, named("Pair(Int),Text")),
        PrimKey::Eq(nested(33)),
    ] {
        let image = image_of(key);
        assert_eq!(validate_image(&image), Err(VmError::InvalidPrimitiveKey));
        assert!(ImageStore::new(image.clone()).is_err());
        // Each of the two passes refuses it alone: the first to run is the one
        // that would render it.
        assert_eq!(
            validate_image_resource_bounds(&image),
            Err(VmError::InvalidPrimitiveKey)
        );
        assert_eq!(
            validate_code_structure(&image.words[0].code, 0),
            Err(VmError::InvalidPrimitiveKey)
        );
    }
    // Deep enough to exhaust the native stack if it were rendered first. The
    // key is leaked, because dropping it recurses too.
    let deep = core::mem::ManuallyDrop::new(PrimKey::Seq(SeqOp::Len, nested(200_000)));
    assert_eq!(deep.spelling(), None);
}
