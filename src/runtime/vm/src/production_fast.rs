// Primitives the production executor runs itself, without a call to their
// handler: the scalar ones, those that only read a value, and `seq.set` and
// `seq.push` on a sequence held once, where nothing is copied and no room is made. A fast path
// takes the operands the primitive is declared for and the inputs it does not
// fault on. For any others it changes nothing, and `run_primitive` runs the
// instruction, so every fault is still reported in one place. A value read out
// of another is checked against the primitive's result type, as after a handler
// (`outputs_valid`): whatever put it there may be a primitive that the registry
// changed. The corpus and the seeded fuzzer run with the fast paths and without
// them (`ProductionProgram::without_fast_paths`).

/// A primitive with a fast path.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum FastPrim {
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Lt,
    Le,
    Gt,
    Ge,
    EqInt,
    And,
    Or,
    Not,
    TextLen,
    TextAt,
    SeqLen,
    SeqAt,
    SeqSet,
    SeqPush,
    NodeCase,
    NodeGet,
}

impl FastPrim {
    /// The fast path of the default registry's primitive `key`, if it has one.
    fn of(key: &PrimKey) -> Option<Self> {
        Some(match key {
            PrimKey::Int(IntOp::Add) => Self::Add,
            PrimKey::Int(IntOp::Sub) => Self::Sub,
            PrimKey::Int(IntOp::Mul) => Self::Mul,
            PrimKey::Int(IntOp::Div) => Self::Div,
            PrimKey::Int(IntOp::Mod) => Self::Mod,
            PrimKey::Cmp(CmpOp::Lt) => Self::Lt,
            PrimKey::Cmp(CmpOp::Le) => Self::Le,
            PrimKey::Cmp(CmpOp::Gt) => Self::Gt,
            PrimKey::Cmp(CmpOp::Ge) => Self::Ge,
            PrimKey::Eq(DataType::Int) => Self::EqInt,
            PrimKey::Bool(BoolOp::And) => Self::And,
            PrimKey::Bool(BoolOp::Or) => Self::Or,
            PrimKey::Bool(BoolOp::Not) => Self::Not,
            PrimKey::Text(TextOp::Len) => Self::TextLen,
            PrimKey::Text(TextOp::At) => Self::TextAt,
            PrimKey::Seq(SeqOp::Len, _) => Self::SeqLen,
            PrimKey::Seq(SeqOp::At, _) => Self::SeqAt,
            PrimKey::Seq(SeqOp::Set, _) => Self::SeqSet,
            PrimKey::Seq(SeqOp::Push, _) => Self::SeqPush,
            PrimKey::CaseOf(_) => Self::NodeCase,
            PrimKey::Node(NodeOp::Get(_), _, _) => Self::NodeGet,
            _ => return None,
        })
    }

    /// The result on two integers, or `None` where the primitive faults or
    /// takes something else. Division and remainder are Euclidean
    /// (`div_int`, `mod_int`). `wraps` is `ProductionMutant::FastWraps`.
    #[inline(always)]
    fn ints(self, left: i64, right: i64, wraps: bool) -> Option<ProdSlot> {
        if wraps {
            match self {
                Self::Add => return Some(ProdSlot::Int(left.wrapping_add(right))),
                Self::Sub => return Some(ProdSlot::Int(left.wrapping_sub(right))),
                Self::Mul => return Some(ProdSlot::Int(left.wrapping_mul(right))),
                _ => {}
            }
        }
        Some(match self {
            Self::Add => ProdSlot::Int(left.checked_add(right)?),
            Self::Sub => ProdSlot::Int(left.checked_sub(right)?),
            Self::Mul => ProdSlot::Int(left.checked_mul(right)?),
            Self::Div => ProdSlot::Int(left.checked_div_euclid(right)?),
            // The remainder by -1 is 0 even where the quotient overflows.
            Self::Mod if right == -1 => ProdSlot::Int(0),
            Self::Mod => ProdSlot::Int(left.checked_rem_euclid(right)?),
            Self::Lt => ProdSlot::Bool(left < right),
            Self::Le => ProdSlot::Bool(left <= right),
            Self::Gt => ProdSlot::Bool(left > right),
            Self::Ge => ProdSlot::Bool(left >= right),
            Self::EqInt => ProdSlot::Bool(left == right),
            _ => return None,
        })
    }
}

/// Whether two type names are equal. They are usually one shared name.
#[inline(always)]
fn same_name(left: &Arc<str>, right: &Arc<str>) -> bool {
    Arc::ptr_eq(left, right) || left == right
}

/// The item at `index` that `item` gives, if there is one.
#[inline(always)]
fn item_at<T>(index: i64, item: impl FnOnce(usize) -> Option<T>) -> Option<T> {
    usize::try_from(index).ok().and_then(item)
}

impl ProdMachine<'_, '_> {
    /// Runs the primitive at `index` of `prims` by its fast path. Returns
    /// `false`, with nothing changed, if the operands on the stack are not
    /// ones it takes. No fast path leaves more values than it took, so none
    /// can pass the stack limit.
    #[inline(always)]
    fn fast_primitive(&mut self, op: FastPrim, index: u32) -> bool {
        #[cfg(test)]
        let planted = self.mutant;
        #[cfg(test)]
        let (wraps, any_element, any_type, any_case, any_result) = (
            planted == Some(ProductionMutant::FastWraps),
            planted == Some(ProductionMutant::FastAnyElement),
            planted == Some(ProductionMutant::FastAnyType),
            planted == Some(ProductionMutant::FastAnyCase),
            planted == Some(ProductionMutant::FastAnyResult),
        );
        #[cfg(not(test))]
        let (wraps, any_element, any_type, any_case, any_result) =
            (false, false, false, false, false);
        #[cfg(test)]
        let any_item = planted == Some(ProductionMutant::FastAnyItem);
        #[cfg(not(test))]
        let any_item = false;
        let any = AnyType {
            sequence: any_element,
            item: any_item,
        };
        let definition = &self.code.prims[index as usize].definition;
        match (op, &mut self.stack[..]) {
            (FastPrim::Not, [.., ProdSlot::Bool(value)]) => *value = !*value,
            (FastPrim::And, [.., ProdSlot::Bool(left), ProdSlot::Bool(right)]) => {
                *left &= *right;
                self.stack.pop();
            }
            (FastPrim::Or, [.., ProdSlot::Bool(left), ProdSlot::Bool(right)]) => {
                *left |= *right;
                self.stack.pop();
            }
            (FastPrim::TextLen, [.., top]) => {
                let ProdSlot::Text(bytes) = &*top else {
                    return false;
                };
                let Ok(length) = i64::try_from(bytes.len()) else {
                    return false;
                };
                *top = ProdSlot::Int(length);
            }
            (FastPrim::TextAt, [.., text, ProdSlot::Int(at)]) => {
                let ProdSlot::Text(bytes) = &*text else {
                    return false;
                };
                let Some(byte) = item_at(*at, |at| bytes.get(at).copied()) else {
                    return false;
                };
                *text = ProdSlot::Int(i64::from(byte));
                self.stack.pop();
            }
            (FastPrim::SeqLen, [.., top]) => {
                let ProdSlot::Seq(items) = &*top else {
                    return false;
                };
                if !any_element && !prod_slot_matches_type(top, &definition.input[0]) {
                    return false;
                }
                let Ok(length) = i64::try_from(items.len()) else {
                    return false;
                };
                *top = ProdSlot::Int(length);
            }
            (FastPrim::SeqAt, [.., sequence, ProdSlot::Int(at)]) => {
                let ProdSlot::Seq(items) = &*sequence else {
                    return false;
                };
                if !any_element && !prod_slot_matches_type(sequence, &definition.input[0]) {
                    return false;
                }
                let Some(item) = item_at(*at, |at| items.get(at)) else {
                    return false;
                };
                if !any_result && !prod_slot_matches_type(&item, &definition.output[0]) {
                    return false;
                }
                *sequence = item;
                self.stack.pop();
            }
            (FastPrim::SeqSet, [.., sequence, ProdSlot::Int(at), item]) => {
                let ProdSlot::Seq(items) = sequence else {
                    return false;
                };
                let (Some(items), Ok(at)) = (Rc::get_mut(items), usize::try_from(*at)) else {
                    return false;
                };
                if !items.swap_in(at, item, &definition.input[0], any) {
                    return false;
                }
                // The item that was there goes with the operands.
                self.stack.truncate(self.stack.len() - 2);
            }
            (FastPrim::SeqPush, [.., sequence, item]) => {
                let ProdSlot::Seq(items) = sequence else {
                    return false;
                };
                let Some(items) = Rc::get_mut(items) else {
                    return false;
                };
                if !items.push_in_room(item, &definition.input[0], any) {
                    return false;
                }
                self.stack.pop();
            }
            (FastPrim::NodeCase, [.., top]) => {
                let (ProdSlot::Node(node), [PrimitiveType::Data(DataType::Named(name))]) =
                    (&*top, &definition.input[..])
                else {
                    return false;
                };
                if !any_type && !same_name(&node.name, name) {
                    return false;
                }
                *top = ProdSlot::Int(i64::from(node.case));
            }
            (FastPrim::NodeGet, [.., top]) => {
                let (
                    ProdSlot::Node(node),
                    [PrimitiveType::Data(DataType::Named(name))],
                    PrimKey::Node(NodeOp::Get(field), _, case),
                ) = (&*top, &definition.input[..], &definition.key)
                else {
                    return false;
                };
                if !any_type && !same_name(&node.name, name) || !any_case && node.case != *case {
                    return false;
                }
                let Some(value) = node.fields.get(*field as usize) else {
                    return false;
                };
                if !any_result && !prod_slot_matches_type(value, &definition.output[0]) {
                    return false;
                }
                *top = value.clone();
            }
            (op, [.., slot @ ProdSlot::Int(_), ProdSlot::Int(right)]) => {
                let ProdSlot::Int(left) = *slot else {
                    return false;
                };
                let Some(value) = op.ints(left, *right, wraps) else {
                    return false;
                };
                *slot = value;
                self.stack.pop();
            }
            _ => return false,
        }
        // Every primitive with a fast path costs one (`compile_instruction`).
        self.charge(1, true);
        self.cost.primitives += 1;
        #[cfg(test)]
        count_fast(op, "fast");
        true
    }

    /// Runs a primitive whose fast path did not take its operands.
    fn fall_back(&mut self, op: FastPrim, index: u32) -> Result<(), Halt> {
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::FastTakesOperand) {
            self.stack.pop();
        }
        let result = self.run_primitive(index);
        #[cfg(test)]
        count_fast(
            op,
            match &result {
                Ok(()) => "done",
                Err(Halt::Trap(trap)) => trap.0.stable_code(),
                Err(Halt::Limit(limit)) => limit.canonical(),
            },
        );
        #[cfg(not(test))]
        let _ = op;
        result
    }
}

#[cfg(test)]
impl ProductionProgram {
    /// The same program with every primitive run by its handler.
    fn without_fast_paths(mut self) -> Self {
        self.code.no_fast_paths = true;
        for instruction in &mut self.code.instrs {
            if let ProdInstr::Fast(_, index) = *instruction {
                *instruction = ProdInstr::Prim(index);
            }
        }
        self
    }
}

#[cfg(test)]
impl ProdCode {
    /// `ProductionMutant::FastReplaced`: a primitive keeps the default's fast
    /// path whatever its handler and its cost are.
    fn fast_by_name(&mut self) {
        for instruction in &mut self.instrs {
            if let ProdInstr::Prim(index) = *instruction
                && let Some(op) = FastPrim::of(&self.prims[index as usize].definition.key)
            {
                *instruction = ProdInstr::Fast(op, index);
            }
        }
    }
}
