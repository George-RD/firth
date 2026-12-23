// A seeded differential fuzzer: type-directed programs that mostly run
// (recursion in tail, non-tail, `call` and `dip` forms, captures read
// once or twice, `quote` and `compose` closures, `if`, World, sequences, texts
// and nodes copied and then written to), compared on both executors. Adapted from a reviewer's fuzzer for PR #266. The
// seeds and the case count are fixed, so a run is deterministic and
// depends on no clock.
//
// Memory: a loop of `dup compose` doubles a quotation's captures each
// turn and aborts the process on allocation failure in both executors,
// and neither has a memory budget yet (todo.vm-production-executor). The
// generator avoids building one. `COMPOSE` is emitted only by rule 21 on
// two quotations whose types it tracks, never as untyped noise, and every
// quotation a recursive word builds is dropped before it recurses (the
// `fix` step keeps only the bottom value, and a quotation there makes the
// next `cmp.gt` a type fault). So compositions per run are bounded by the
// generated code's size, not by the step budget.

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }

    fn chance(&mut self, percent: u64) -> bool {
        self.below(100) < percent
    }
}

fn ins(op: Op, operand: Option<Operand>) -> Instruction {
    Instruction { op, operand }
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum T {
    I,
    B,
    S,
    /// A `Seq Bool`.
    L,
    Y,
    /// A `Seq Seq Int`.
    Z,
    /// A `Seq Text`.
    U,
    /// A `Tree` of `node_types`, in its second case.
    N,
    /// A `Side` of `node_types`, in its second case.
    D,
    Q,
    W,
    X,
}

struct Gen {
    rng: Rng,
}

fn i_(v: i64) -> Instruction {
    ins(Op::PushLiteral, Some(Operand::Literal(Value::Int(v))))
}
fn b_(v: bool) -> Instruction {
    ins(Op::PushLiteral, Some(Operand::Literal(Value::Bool(v))))
}
fn p_(name: &str) -> Instruction {
    ins(Op::Prim, Some(Operand::Primitive(key(name))))
}
fn w_(name: &str) -> Instruction {
    ins(Op::CallWord, Some(Operand::Word(String::from(name))))
}
fn q_(code: Vec<Instruction>) -> Instruction {
    ins(
        Op::PushQuote,
        Some(Operand::Quote(Quotation {
            code,
            captures: Vec::new(),
            consumed: Vec::new(),
        })),
    )
}
fn o_(op: Op) -> Instruction {
    ins(op, None)
}

/// Code that writes to a sequence or text on top of the stack.
fn write_to(kind: T) -> Option<Vec<Instruction>> {
    match kind {
        T::S => Some(vec![i_(0), i_(66), p_("seq.set[Int]")]),
        T::L => Some(vec![i_(0), b_(false), p_("seq.set[Bool]")]),
        T::Z => {
            let row = ins(Op::PushLiteral, Some(Operand::Literal(seq_int(&[9]))));
            Some(vec![i_(0), row, p_("seq.set[Seq(Int)]")])
        }
        T::U => {
            let item = ins(Op::PushLiteral, Some(Operand::Literal(text(b"bc"))));
            Some(vec![i_(0), item, p_("seq.set[Text]")])
        }
        T::Y => {
            let other = ins(Op::PushLiteral, Some(Operand::Literal(text(b"!"))));
            Some(vec![other, p_("text.concat")])
        }
        T::N => Some(vec![i_(66), p_("node.put[Tree,1,0]")]),
        _ => None,
    }
}

impl Gen {
    fn small(&mut self) -> i64 {
        match self.rng.below(12) {
            0 => i64::MAX,
            1 => i64::MIN,
            2 => -1,
            3 => 0,
            _ => self.rng.below(5) as i64,
        }
    }

    // Generates code that starts from `st` (abstract, top last) and
    // updates `st`. `caps` are the types of the enclosing quotation's
    // captures (all readable; linear ones are read at most once).
    fn body(
        &mut self,
        st: &mut Vec<T>,
        caps: &mut [Option<T>],
        depth: usize,
        len: u64,
    ) -> Vec<Instruction> {
        let mut code = Vec::new();
        for _ in 0..len {
            self.one(&mut code, st, caps, depth);
        }
        code
    }

    fn one(
        &mut self,
        code: &mut Vec<Instruction>,
        st: &mut Vec<T>,
        caps: &mut [Option<T>],
        depth: usize,
    ) {
        let top = st.last().copied();
        let second = if st.len() >= 2 {
            Some(st[st.len() - 2])
        } else {
            None
        };
        // 3% pure noise.
        if self.rng.chance(3) {
            let noise = [
                o_(Op::Dup),
                o_(Op::Drop),
                o_(Op::Swap),
                o_(Op::Call),
                o_(Op::Dip),
                o_(Op::If),
                p_("int.add"),
                p_("io.read-line"),
                w_("a"),
            ];
            code.push(noise[self.rng.below(noise.len() as u64) as usize].clone());
            *st = vec![T::X; st.len()];
            return;
        }
        if self.rng.chance(3) {
            self.fast_path(code, st);
            return;
        }
        match self.rng.below(36) {
            // A literal quotation that owns a linear capture its body
            // never reads, called: the run must trap `resource-fault`
            // when that frame ends, also when its last instruction is a
            // tail transfer (`call`).
            24 if self.rng.chance(25) => {
                let body = match self.rng.below(3) {
                    0 => vec![q_(Vec::new()), o_(Op::Call)],
                    1 => vec![i_(self.small()), o_(Op::Drop)],
                    _ => Vec::new(),
                };
                code.push(ins(
                    Op::PushQuote,
                    Some(Operand::Quote(Quotation {
                        code: body,
                        captures: vec![Value::PrimitiveValue {
                            tag: 1,
                            bytes: Vec::new(),
                        }],
                        consumed: vec![false],
                    })),
                ));
                code.push(o_(Op::Call));
            }
            // The same value one quotation deeper, moved out by the inner
            // one, or read twice, which faults where it stands.
            24 if self.rng.chance(20) => {
                let reads = if self.rng.chance(30) { 2 } else { 1 };
                code.push(ins(
                    Op::PushQuote,
                    Some(Operand::Quote(nested_linear(vec![push_capture(0); reads]))),
                ));
                code.push(o_(Op::Call));
                st.push(T::X);
            }
            0 | 1 => {
                code.push(i_(self.small()));
                st.push(T::I);
            }
            2 => {
                code.push(b_(self.rng.chance(50)));
                st.push(T::B);
            }
            3 => {
                let n = self.rng.below(4);
                code.push(ins(
                    Op::PushLiteral,
                    Some(Operand::Literal(Value::Seq(SeqValue::Ints(
                        (0..n as i64).map(|k| k * 3).collect(),
                    )))),
                ));
                st.push(T::S);
            }
            4 if top == Some(T::I) && second == Some(T::I) => {
                let ops = ["int.add", "int.sub", "int.mul", "int.div", "int.mod"];
                code.push(p_(ops[self.rng.below(5) as usize]));
                st.pop();
                st.pop();
                st.push(T::I);
            }
            5 if top == Some(T::I) && second == Some(T::I) => {
                let ops = ["cmp.lt", "eq[Int]", "cmp.le", "cmp.gt", "cmp.ge"];
                code.push(p_(ops[self.rng.below(5) as usize]));
                st.pop();
                st.pop();
                st.push(T::B);
            }
            6 if top == Some(T::I) && second == Some(T::S) => {
                if self.rng.chance(50) {
                    code.push(p_("seq.at[Int]"));
                    st.pop();
                    st.pop();
                    st.push(T::I);
                } else {
                    code.push(p_("seq.push[Int]"));
                    st.pop();
                }
            }
            7 if top == Some(T::S) => {
                if self.rng.chance(50) {
                    code.push(p_("seq.len[Int]"));
                    st.pop();
                    st.push(T::I);
                } else {
                    code.push(i_(self.rng.below(4) as i64 - 1));
                    code.push(i_(7));
                    code.push(p_("seq.set[Int]"));
                }
            }
            8 if top.is_some_and(|t| t != T::W && t != T::X) => {
                code.push(o_(Op::Dup));
                st.push(top.unwrap());
            }
            9 if top.is_some_and(|t| t != T::W) => {
                code.push(o_(Op::Drop));
                st.pop();
            }
            10 if st.len() >= 2 => {
                code.push(o_(Op::Swap));
                let n = st.len();
                st.swap(n - 1, n - 2);
            }
            11 if !st.is_empty() => {
                let d = self.rng.below(st.len().min(5) as u64) as usize;
                let idx = st.len() - 1 - d;
                if self.rng.chance(50) {
                    code.push(ins(Op::Roll, Some(Operand::Depth(d as u64))));
                    let t = st.remove(idx);
                    st.push(t);
                } else if st[idx] != T::W {
                    code.push(ins(Op::Pick, Some(Operand::Depth(d as u64))));
                    st.push(st[idx]);
                }
            }
            12 if !st.is_empty() => {
                // value quote [call | keep]
                code.push(o_(Op::Quote));
                let t = st.pop().unwrap();
                if self.rng.chance(60) {
                    code.push(o_(Op::Call));
                    st.push(t);
                } else {
                    st.push(if t == T::W { T::X } else { T::Q });
                }
            }
            13 | 14 if depth < 4 => {
                // [ body ] call, possibly composed from two parts or with
                // a literal capture.
                let mut inner = st.clone();
                let quote = self.quote_for(&mut inner, depth);
                code.extend(quote);
                code.push(o_(Op::Call));
                *st = inner;
            }
            15 if depth < 4 && !st.is_empty() => {
                let kept = st.pop().unwrap();
                let mut inner = st.clone();
                let quote = self.quote_for(&mut inner, depth);
                code.extend(quote);
                code.push(o_(Op::Dip));
                *st = inner;
                st.push(kept);
            }
            16 if depth < 4 => {
                // cond [t] [f] if
                if top == Some(T::B) {
                    st.pop();
                } else if top == Some(T::I) && second == Some(T::I) {
                    code.push(p_("cmp.lt"));
                    st.pop();
                    st.pop();
                } else {
                    code.push(b_(self.rng.chance(50)));
                }
                let start = st.clone();
                let mut t_st = start.clone();
                let t = self.quote_for(&mut t_st, depth);
                let f = if self.rng.chance(50) {
                    t.clone()
                } else {
                    let mut f_st = start.clone();
                    self.quote_for(&mut f_st, depth)
                };
                code.extend(t);
                code.extend(f);
                code.push(o_(Op::If));
                *st = t_st;
            }
            17 if top == Some(T::I) => {
                // n a / n b : the recursive words consume an Int and push one
                code.push(w_(if self.rng.chance(50) { "a" } else { "b" }));
            }
            18 if !caps.is_empty() => {
                let k = self.rng.below(caps.len() as u64) as usize;
                if let Some(t) = caps[k] {
                    code.push(ins(Op::PushCapture, Some(Operand::Capture(k as u64))));
                    st.push(t);
                    if t == T::W {
                        caps[k] = None;
                    } else if let Some(write) = write_to(t)
                        && self.rng.chance(50)
                    {
                        // The copy is written to and the capture read again.
                        code.extend(write);
                        code.push(ins(Op::PushCapture, Some(Operand::Capture(k as u64))));
                        st.push(t);
                    } else if self.rng.chance(30) {
                        // The same capture again: only the last read
                        // of a capture may move it.
                        code.push(ins(Op::PushCapture, Some(Operand::Capture(k as u64))));
                        st.push(t);
                    }
                }
            }
            // An effect, wherever the World is: brought to the top first.
            19 | 25..28 if st.contains(&T::W) => {
                let at = st.iter().position(|t| *t == T::W).unwrap();
                let depth = st.len() - 1 - at;
                code.push(ins(Op::Roll, Some(Operand::Depth(depth as u64))));
                st.remove(at);
                st.push(T::W);
                self.effect(code, st);
            }
            20 if top == Some(T::W) => {
                // World quote call / World quote [ effect ] compose call
                code.push(o_(Op::Quote));
                if self.rng.chance(50) {
                    let mut effect = Vec::new();
                    self.effect(&mut effect, st);
                    code.push(q_(effect));
                    code.push(o_(Op::Compose));
                }
                code.push(o_(Op::Call));
            }
            21 if top == Some(T::Q) && second == Some(T::Q) => {
                code.push(o_(Op::Compose));
                st.pop();
            }
            22 if top == Some(T::Q) => {
                code.push(o_(Op::Call));
                st.pop();
                *st = vec![T::X; st.len()];
            }
            // A sequence or text made, or one already there copied; then one
            // of the two copies is written to or read, and the other stays.
            28..=35 => self.share_and_use(code, st),
            _ => {
                code.push(i_(self.rng.below(3) as i64));
                st.push(T::I);
            }
        }
    }

    // A sequence or a text, of one to three elements.
    fn shareable(&mut self) -> (T, Value) {
        let length = 1 + self.rng.below(3) as usize;
        match self.rng.below(6) {
            0 => (T::S, seq_int(&vec![65; length])),
            1 => (T::N, many(65, vec![leaf(); length])),
            2 => (T::L, seq_bool(&vec![true; length])),
            3 => (T::Z, rows(&vec![&[65, 66][..]; length])),
            4 => (T::U, seq_text(&vec![&b"a"[..]; length])),
            _ => (T::Y, text(&vec![b'a'; length])),
        }
    }

    // Leaves the copies on the stack, so a write that reaches the wrong one
    // shows in the result.
    fn share_and_use(&mut self, code: &mut Vec<Instruction>, st: &mut Vec<T>) {
        let held = st
            .iter()
            .rev()
            .position(|t| matches!(t, T::S | T::L | T::Y | T::Z | T::U | T::N));
        let kind = match held {
            Some(depth) if self.rng.chance(70) => {
                code.push(ins(Op::Pick, Some(Operand::Depth(depth as u64))));
                st[st.len() - 1 - depth]
            }
            _ => {
                let (kind, value) = self.shareable();
                code.push(ins(Op::PushLiteral, Some(Operand::Literal(value))));
                st.push(kind);
                code.push(o_(Op::Dup));
                kind
            }
        };
        st.push(kind);
        if self.rng.chance(30) {
            // The value below is the one used.
            code.push(o_(Op::Swap));
            let n = st.len();
            st.swap(n - 1, n - 2);
            if st[n - 1] != kind {
                return;
            }
        }
        let index = i_(self.rng.below(8) as i64 / 3);
        // Not joined to themselves: `WriteThrough(Literals)` would then double a
        // literal at every turn of a loop.
        let item = |value| ins(Op::PushLiteral, Some(Operand::Literal(value)));
        let kids = |count| seq_of(named("Tree"), vec![leaf(); count]);
        let (operands, name, result) = match (kind, self.rng.below(9)) {
            (T::S, 0 | 1) => (vec![index, i_(66)], "seq.set[Int]", T::S),
            (T::S, 2 | 3) => (vec![i_(67)], "seq.push[Int]", T::S),
            (T::S, 4) => (vec![], "text.from-bytes", T::Y),
            (T::S, 5) => (vec![index], "seq.at[Int]", T::I),
            (T::S, 6) => (vec![i_(0), index], "seq.slice[Int]", T::S),
            (T::S, 7) => (vec![item(seq_int(&[8]))], "seq.concat[Int]", T::S),
            (T::S, _) => (vec![], "seq.len[Int]", T::I),
            // The items of a sequence of sequences and of texts, which are
            // shared with it, are taken out, put back and used after it.
            (T::Z, 0) => (vec![index, item(seq_int(&[9]))], "seq.set[Seq(Int)]", T::Z),
            (T::Z, 1) => (vec![item(seq_int(&[9]))], "seq.push[Seq(Int)]", T::Z),
            (T::Z, 2) => (
                vec![o_(Op::Dup), i_(0), p_("seq.at[Seq(Int)]")],
                "seq.push[Seq(Int)]",
                T::Z,
            ),
            (T::Z, 3) => (vec![i_(0), index], "seq.slice[Seq(Int)]", T::Z),
            (T::Z, 4) => (vec![item(rows(&[&[8]]))], "seq.concat[Seq(Int)]", T::Z),
            (T::Z, 5) => (vec![o_(Op::Dup)], "eq[Seq(Seq(Int))]", T::B),
            (T::Z, _) => (vec![index], "seq.at[Seq(Int)]", T::S),
            (T::U, 0) => (vec![index, item(text(b"bc"))], "seq.set[Text]", T::U),
            (T::U, 1) => (vec![item(text(b"bc"))], "seq.push[Text]", T::U),
            (T::U, 2) => (vec![item(seq_text(&[b"d"]))], "seq.concat[Text]", T::U),
            (T::U, 3) => (vec![], "seq.len[Text]", T::I),
            (T::U, _) => (vec![index], "seq.at[Text]", T::Y),
            (T::N, 0 | 1) => (vec![i_(67)], "node.put[Tree,1,0]", T::N),
            (T::N, 2) => (vec![item(kids(2))], "node.put[Tree,1,1]", T::N),
            // The children, which the tree holds, are taken out, written to
            // and put back in it.
            (T::N, 3 | 4) => (
                vec![
                    o_(Op::Dup),
                    p_("node.get[Tree,1,1]"),
                    item(leaf()),
                    p_("seq.push[@Tree]"),
                ],
                "node.put[Tree,1,1]",
                T::N,
            ),
            (T::N, 5) => (vec![], "node.get[Tree,1,0]", T::I),
            (T::N, 6) => (vec![], "node.case[Tree]", T::I),
            // Another case, which faults.
            (T::N, 7) if index == i_(2) => (vec![], "node.get[Tree,2,1]", T::X),
            (T::N, _) => (vec![o_(Op::Dup)], "eq[@Tree]", T::B),
            (T::L, 0..=2) => (vec![index, b_(false)], "seq.set[Bool]", T::L),
            (T::L, 3 | 4) => (vec![b_(false)], "seq.push[Bool]", T::L),
            (T::L, 5) => (vec![index], "seq.at[Bool]", T::B),
            (T::L, _) => (vec![], "seq.len[Bool]", T::I),
            (_, 0 | 1) => {
                let other = ins(Op::PushLiteral, Some(Operand::Literal(text(b"!"))));
                (vec![other], "text.concat", T::Y)
            }
            (_, 2) => (vec![o_(Op::Dup)], "text.concat", T::Y),
            (_, 3) => (vec![i_(1), i_(2)], "text.slice", T::Y),
            (_, 4) => (vec![], "text.to-bytes", T::S),
            (_, 5) => (vec![index], "text.at", T::I),
            (_, _) => (vec![o_(Op::Dup)], "text.lt", T::B),
        };
        code.extend(operands);
        code.push(p_(name));
        st.pop();
        st.push(result);
    }

    // A primitive with a fast path, on operands of its own: mostly of its
    // types, now and then with one of another.
    fn fast_path(&mut self, code: &mut Vec<Instruction>, st: &mut Vec<T>) {
        const INTS: &[T] = &[T::I, T::I];
        const BOOLS: &[T] = &[T::B, T::B];
        let (name, operands, result) = match self.rng.below(24) {
            0 => ("int.add", INTS, T::I),
            1 => ("int.sub", INTS, T::I),
            2 => ("int.mul", INTS, T::I),
            3 => ("int.div", INTS, T::I),
            4 => ("int.mod", INTS, T::I),
            5 => ("cmp.lt", INTS, T::B),
            6 => ("cmp.le", INTS, T::B),
            7 => ("cmp.gt", INTS, T::B),
            8 => ("cmp.ge", INTS, T::B),
            9 => ("eq[Int]", INTS, T::B),
            10 => ("bool.and", BOOLS, T::B),
            11 => ("bool.or", BOOLS, T::B),
            12 => ("bool.not", &[T::B][..], T::B),
            13 => ("text.len", &[T::Y][..], T::I),
            14 => ("text.at", &[T::Y, T::I][..], T::I),
            15 => ("seq.len[Int]", &[T::S][..], T::I),
            16 => ("seq.len[Text]", &[T::U][..], T::I),
            17 => ("seq.at[Int]", &[T::S, T::I][..], T::I),
            18 => ("seq.at[Text]", &[T::U, T::I][..], T::Y),
            19 | 20 => ("node.case[Tree]", &[T::N][..], T::I),
            21 => ("node.get[Side,1,0]", &[T::D][..], T::I),
            _ => ("node.get[Tree,1,0]", &[T::N][..], T::I),
        };
        for kind in operands {
            let kind = if self.rng.chance(6) { T::X } else { *kind };
            let value = match kind {
                T::I => Value::Int(self.small()),
                T::B => Value::Bool(self.rng.chance(50)),
                T::Y => text(b"ab"),
                // A sequence of another element type, now and then.
                T::S if self.rng.chance(8) => seq_bool(&[true, false]),
                T::S => seq_int(&[65, 66]),
                T::U if self.rng.chance(8) => seq_int(&[65, 66]),
                T::U => seq_text(&[b"a", b"b"]),
                // Another case, now and then.
                T::N if self.rng.chance(15) => leaf(),
                T::N => many(65, vec![leaf()]),
                T::D => side(u32::from(!self.rng.chance(15)), 65),
                _ => match self.rng.below(5) {
                    0 => Value::Int(0),
                    1 => Value::Bool(false),
                    2 => chain(&[1]),
                    3 => rows(&[&[65]]),
                    _ => seq_bool(&[true, false]),
                },
            };
            code.push(ins(Op::PushLiteral, Some(Operand::Literal(value))));
        }
        code.push(p_(name));
        st.push(result);
    }

    // One I/O primitive, with its arguments, from a stack with the World
    // on top.
    fn effect(&mut self, code: &mut Vec<Instruction>, st: &mut Vec<T>) {
        let names: [&[u8]; 5] = [b"f", b"ro", b"secret", b"new", b""];
        let mut texts = |rng: &mut Rng, count: usize| {
            for _ in 0..count {
                code.push(ins(
                    Op::PushLiteral,
                    Some(Operand::Literal(text(
                        names[rng.below(names.len() as u64) as usize],
                    ))),
                ));
            }
        };
        let (name, results): (_, &[T]) = match self.rng.below(8) {
            0 => ("io.read-line", &[T::Y, T::B]),
            1 => ("io.read-all", &[T::Y]),
            2 => {
                texts(&mut self.rng, 1);
                ("io.write-out", &[])
            }
            3 => {
                texts(&mut self.rng, 1);
                ("io.write-err", &[])
            }
            4 => ("io.arg-count", &[T::I]),
            5 => {
                code.push(i_(self.rng.below(4) as i64 - 1));
                ("io.arg", &[T::Y, T::B])
            }
            6 => {
                texts(&mut self.rng, 1);
                ("io.read-file", &[T::Y, T::B])
            }
            _ => {
                texts(&mut self.rng, 2);
                ("io.write-file", &[T::B])
            }
        };
        code.push(p_(name));
        st.extend(results);
    }

    // Pushes a quotation whose body runs from `st`; leaves its result in
    // `st`.
    fn quote_for(&mut self, st: &mut Vec<T>, depth: usize) -> Vec<Instruction> {
        let len = 1 + self.rng.below(5);
        match self.rng.below(4) {
            0 => {
                // two literal parts composed
                let a = self.body(st, &mut Vec::new(), depth + 1, len);
                let b = self.body(st, &mut Vec::new(), depth + 1, len);
                vec![q_(a), q_(b), o_(Op::Compose)]
            }
            1 => {
                // a literal quotation with captures
                let extra = self.rng.below(2) as usize;
                let ncaps = 1 + extra;
                let mut caps = Vec::new();
                let mut values = Vec::new();
                for _ in 0..ncaps {
                    let (kind, value) = match self.rng.below(4) {
                        0 => (T::I, Value::Int(self.small())),
                        1 => (T::B, Value::Bool(self.rng.chance(50))),
                        _ => self.shareable(),
                    };
                    values.push(value);
                    caps.push(Some(kind));
                }
                let code = self.body(st, &mut caps, depth + 1, len);
                vec![ins(
                    Op::PushQuote,
                    Some(Operand::Quote(Quotation {
                        code,
                        consumed: vec![false; values.len()],
                        captures: values,
                    })),
                )]
            }
            2 => {
                // a value quoted then composed with a body that uses it
                let (kind, value) = if self.rng.chance(50) {
                    (T::I, Value::Int(self.small()))
                } else {
                    self.shareable()
                };
                st.push(kind);
                let b = self.body(st, &mut Vec::new(), depth + 1, len);
                let value = ins(Op::PushLiteral, Some(Operand::Literal(value)));
                vec![value, o_(Op::Quote), q_(b), o_(Op::Compose)]
            }
            _ => {
                let b = self.body(st, &mut Vec::new(), depth + 1, len);
                vec![q_(b)]
            }
        }
    }

    // A recursive word ( n -- m ): counts n down, running a generated
    // body each time, in tail or non-tail position, maybe through dip.
    fn recursive(&mut self, name: &str, other: &str) -> Vec<Instruction> {
        let mut st = vec![T::I];
        let steps = self.rng.below(4);
        let step = self.body(&mut st, &mut Vec::new(), 2, steps);
        // restore to a single Int as best we can
        let mut fix = Vec::new();
        while st.len() > 1 {
            fix.push(o_(Op::Drop));
            st.pop();
        }
        let callee = if self.rng.chance(70) { name } else { other };
        let recur = match self.rng.below(5) {
            0 => vec![w_(callee)],
            1 => vec![w_(callee), i_(1), p_("int.add")],
            2 => vec![q_(vec![w_(callee)]), o_(Op::Call)],
            // Every turn writes to the same literal and adds what it reads.
            3 => {
                let literal = ins(Op::PushLiteral, Some(Operand::Literal(seq_int(&[65]))));
                let write = [literal, i_(67), p_("seq.push[Int]"), p_("seq.len[Int]")];
                let mut code = vec![w_(callee)];
                code.extend(write);
                code.push(p_("int.add"));
                code
            }
            _ => vec![
                i_(0),
                o_(Op::Swap),
                q_(vec![w_(callee)]),
                o_(Op::Dip),
                p_("int.add"),
            ],
        };
        let mut then = vec![i_(1), p_("int.sub")];
        then.extend(step);
        then.extend(fix);
        then.extend(recur);
        vec![
            o_(Op::Dup),
            i_(0),
            p_("cmp.gt"),
            q_(then),
            q_(vec![]),
            o_(Op::If),
        ]
    }
}

/// The world a generated program starts from.
fn fuzz_world() -> WorldState {
    let file = |contents: Option<&[u8]>, writable| FileEntry {
        contents: contents.map(<[u8]>::to_vec),
        writable,
    };
    WorldState {
        stdin: b"a\n\n\xffb\r\nc".to_vec(),
        args: vec![b"x".to_vec(), b"-y".to_vec()],
        files: [
            (b"f".to_vec(), file(Some(b"1\n"), true)),
            (b"ro".to_vec(), file(Some(b"2"), false)),
            (b"secret".to_vec(), file(None, true)),
        ]
        .into(),
        ..WorldState::default()
    }
}

/// Runs `cases` generated programs from `seed` on both executors, the
/// production one with `mutant` planted. Returns the cases that
/// disagree and how many ran to completion. With a mutant it stops at the
/// first that disagrees; without one, the production executor must also report
/// the same without its fused instructions and its fast paths. And with a
/// frame limit and a stack limit of its own, which the conformance executor
/// does not have, each program must stop where it does without them.
fn fuzz_structured(seed: u64, cases: u64, mutant: Option<ProductionMutant>) -> (Vec<String>, u64) {
    let registry = default_registry();
    let mut g = Gen { rng: Rng(seed) };
    let mut spaces = Rng(!seed);
    let mut failures = Vec::new();
    let mut complete = 0;
    for case in 0..cases {
        if mutant.is_some() && !failures.is_empty() {
            break;
        }
        let a = g.recursive("a", "b");
        let b = g.recursive("b", "a");
        let mut st = Vec::new();
        let mut stack = Vec::new();
        for _ in 0..g.rng.below(3) {
            stack.push(Value::Int(g.rng.below(6) as i64));
            st.push(T::I);
        }
        let mut reference_host = None;
        if g.rng.chance(40) {
            stack.push(Value::World);
            st.push(T::W);
            reference_host = Some(ScriptedHost::new(fuzz_world()));
        }
        let mut host = reference_host.clone();
        let first_host = reference_host.clone();
        let len = 3 + g.rng.below(14);
        // Now and then the initial stack holds a quotation over a linear one.
        let nested = g.rng.chance(5);
        if nested {
            stack.push(Value::Quotation(nested_linear(vec![push_capture(0)])));
            st.push(T::X);
        }
        let mut main = g.body(&mut st, &mut Vec::new(), 0, len);
        if nested {
            main.insert(0, o_(Op::Call));
        }
        let words = vec![
            fixture_word("a", a),
            fixture_word("b", b),
            fixture_word("main", main),
        ];
        let image = seal_image_with_types(1, node_types(), words);
        let fuel = [5_u64, 50, 500, 2000][g.rng.below(4) as usize];
        let conformance = conformance_diagnostic_entry(
            &image,
            "main",
            stack.clone(),
            fuel,
            &registry,
            None,
            reference_host.as_mut().map(|host| host as &mut dyn Host),
            MAX_TRACE_EVENTS,
        );
        if matches!(conformance, ExecutionOutcome::Complete(_)) {
            complete += 1;
        }
        let stack_copy = stack.clone();
        let limits = limits_for_fuel(fuel);
        let tight = ProductionLimits {
            max_frames: 1 + spaces.below(8) as usize,
            max_stack: 2 + spaces.below(14) as usize,
            ..limits
        };
        // What each pair of runs must agree on, and the pair.
        let mut plain = Vec::new();
        let production = match ProductionProgram::load(&image, &registry) {
            Ok(program) => {
                let run = |program: &ProductionProgram, limits, mutant| {
                    let mut host = first_host.clone();
                    let host = host.as_mut().map(|host| host as &mut dyn Host);
                    program.run_configured("main", stack.clone(), limits, host, mutant)
                };
                let host = host.as_mut().map(|host| host as &mut dyn Host);
                let report = program.run_configured("main", stack.clone(), limits, host, mutant);
                let stopped = run(&program, tight, mutant);
                let program = program.without_fusing();
                if mutant.is_none() {
                    let fast = run(&program, limits, None);
                    plain.push(("report without fusing", fast, report.clone()));
                }
                let program = program.without_fast_paths();
                if mutant.is_none() {
                    let slow = run(&program, limits, None);
                    plain.push(("report without fast paths", slow, report.clone()));
                }
                let slow = run(&program, tight, None);
                plain.push(("report within tight limits", slow, stopped));
                report
            }
            Err(error) => refused(error),
        };
        let verdict = compare_production(&conformance, &production, false).and_then(|_| {
            for (what, plain, found) in &plain {
                same(what, plain, found)?;
            }
            same(
                "world",
                reference_host.map(ScriptedHost::into_state),
                host.map(ScriptedHost::into_state),
            )
        });
        if let Err(mismatch) = verdict {
            // Enough to replay the case: every word, the initial stack
            // and the fuel.
            failures.push(alloc::format!(
                "seed {seed:#x} case {case}: {mismatch}\n  fuel {fuel}, stack {:?}\n  words {:?}",
                stack_copy,
                image
                    .words
                    .iter()
                    .map(|word| (&word.name, &word.code))
                    .collect::<Vec<_>>()
            ));
        }
    }
    (failures, complete)
}

const FUZZ_SEEDS: [u64; 2] = [0x1234_5678_9ABC_DEF1, 0x0F1E_2D3C_4B5A_6978];
const FUZZ_CASES: u64 = 2000;

/// Runs on a thread with a larger native stack: the conformance executor
/// recurses natively up to `MAX_CALL_DEPTH` frames in a debug build.
fn on_fuzz_stack<T: Send + 'static>(body: impl FnOnce() -> T + Send + 'static) -> T {
    std::thread::Builder::new()
        .stack_size(64 << 20)
        .spawn(body)
        .expect("thread starts")
        .join()
        .expect("no panic")
}

#[test]
fn seeded_structured_programs_agree_on_both_executors() {
    let (failures, complete, counts, fused) = on_fuzz_stack(|| {
        FAST_COUNTS.take();
        FUSED_COUNTS.take();
        let mut failures = Vec::new();
        let mut complete = 0;
        for seed in FUZZ_SEEDS {
            let (found, done) = fuzz_structured(seed, FUZZ_CASES, None);
            failures.extend(found);
            complete += done;
        }
        (failures, complete, FAST_COUNTS.take(), FUSED_COUNTS.take())
    });
    assert!(failures.is_empty(), "{}", failures.join("\n"));
    // The generator writes programs that run, not only faults: more than
    // 30% of the 4,000 cases complete.
    assert!(complete * 10 > 3 * 2 * FUZZ_CASES, "{complete} complete");
    assert_eq!(fast_counts_missing(&counts), vec![], "{counts:?}");
    // Every fused instruction runs as one, and apart.
    assert_eq!(fused.len(), 6, "{fused:?}");
}

/// Each planted defect makes the seeded fuzzer fail (rule 9), including
/// the two the hand-written corpus once missed. The exceptions are the
/// three `DroppedSiteLocation` defects and `SelectedBranchOnly`: the
/// generator never reads a linear capture twice, pushes a linear literal
/// twice from one origin or gives `IF` a linear branch, so it cannot
/// reach those sites (0 failing programs on either seed); the corpus
/// rejects each of them.
#[test]
fn the_seeded_fuzzer_rejects_every_planted_defect() {
    let missed = on_fuzz_stack(|| {
        MUTANTS
            .iter()
            .chain(&[
                ProductionMutant::FusedRoom,
                ProductionMutant::FusedFrames,
                ProductionMutant::FusedPastLimit,
            ])
            .filter(|mutant| {
                !matches!(
                    mutant,
                    ProductionMutant::DroppedSiteLocation(_) | ProductionMutant::SelectedBranchOnly
                )
            })
            .filter(|mutant| {
                FUZZ_SEEDS.iter().all(|seed| {
                    fuzz_structured(*seed, FUZZ_CASES, Some(**mutant))
                        .0
                        .is_empty()
                })
            })
            .copied()
            .collect::<Vec<_>>()
    });
    assert!(missed.is_empty(), "not detected: {missed:?}");
}
