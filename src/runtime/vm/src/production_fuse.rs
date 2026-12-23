// Instructions that the compiler writes one after another, run as one: an
// integer literal and a scalar primitive, two quotation literals and `IF`, a
// quotation literal and `DIP`. `fuse` puts the fused instruction in the place
// of the first of them and leaves the others where they are, so no `pc`
// changes. A fused instruction runs only if none of its parts would stop the
// run or have to grow a vector. Otherwise it changes nothing and does what the
// first of them does, and the others follow by themselves, so every stop and
// every fault is where it was.

impl ProdCode {
    /// Whether a quotation literal has no captures, so that entering it needs
    /// no value.
    fn is_plain(&self, id: u32) -> bool {
        self.quotes
            .get(id as usize)
            .is_some_and(|quote| quote.captured.is_none() && !quote.linear)
    }

    fn fuse(&self, body: &mut [ProdInstr]) {
        #[cfg(test)]
        if self.no_fusing {
            return;
        }
        for at in 0..body.len() {
            let fused = match body[at..] {
                [ProdInstr::PushInt(value), ProdInstr::Fast(op, _), ..] if op.takes_ints() => {
                    ProdInstr::IntThen(op, value)
                }
                [
                    ProdInstr::PushQuote(yes),
                    ProdInstr::PushQuote(no),
                    ProdInstr::If,
                    ..,
                ] if self.is_plain(yes) && self.is_plain(no) => ProdInstr::IfThenElse(yes, no),
                [ProdInstr::PushQuote(id), ProdInstr::Dip, ..] if self.is_plain(id) => {
                    ProdInstr::DipQuote(id)
                }
                _ => continue,
            };
            body[at] = fused;
        }
    }
}

impl ProdMachine<'_, '_> {
    /// `PUSH_LITERAL right` and the primitive `op` of two integers. Returns
    /// `false`, with nothing changed, if they must run apart; so do the two
    /// below.
    #[inline(always)]
    fn int_then(&mut self, op: FastPrim, right: i64) -> bool {
        #[cfg(test)]
        let wraps = self.mutant == Some(ProductionMutant::FastWraps);
        #[cfg(not(test))]
        let wraps = false;
        if !self.within(2, 1) {
            return false;
        }
        let Some(slot) = self.stack.last_mut() else {
            return false;
        };
        let ProdSlot::Int(left) = *slot else {
            return false;
        };
        let Some(value) = op.ints(left, right, wraps) else {
            return false;
        };
        *slot = value;
        self.cost.steps += 2;
        self.cost.primitives += 1;
        self.current.pc += 2;
        true
    }

    /// `PUSH_QUOTE yes`, `PUSH_QUOTE no` and `IF`.
    #[inline(always)]
    fn if_then_else(&mut self, yes: u32, no: u32) -> bool {
        if !self.within(3, 2) {
            return false;
        }
        let Some(ProdSlot::Bool(condition)) = self.stack.last() else {
            return false;
        };
        let condition = *condition;
        #[cfg(test)]
        let condition = condition != (self.mutant == Some(ProductionMutant::FusedBranch));
        // `IF` is the instruction that transfers control.
        let first = self.current.pc;
        self.current.pc += 2;
        let tail = self.in_tail();
        if !tail && !self.frame_fits() {
            self.current.pc = first;
            return false;
        }
        self.stack.pop();
        self.cost.steps += 3;
        #[cfg(test)]
        match self.mutant {
            Some(ProductionMutant::FusedCharge) => self.cost.steps -= 1,
            Some(ProductionMutant::FusedPc) => self.current.pc -= 1,
            _ => {}
        }
        self.enter_literal(if condition { yes } else { no }, tail, 0);
        true
    }

    /// `PUSH_QUOTE id` and `DIP`.
    #[inline(always)]
    fn dip_quote(&mut self, id: u32) -> bool {
        if !self.within(2, 1) || !self.frame_fits() || self.dips.len() == self.dips.capacity() {
            return false;
        }
        let Some(protected) = self.stack.pop() else {
            return false;
        };
        self.dips.push(protected);
        self.cost.steps += 2;
        self.current.pc += 1;
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::FusedDip) {
            self.enter_literal(id, false, 0);
            return true;
        }
        self.enter_literal(id, false, RESTORE_DIP);
        true
    }

    /// Whether `steps` more instructions, with at most `values` more values on
    /// the stack than now, stay within the limits and do not grow the stack.
    /// A stack that has to grow does so for the first of the parts by itself,
    /// which reports a failure.
    #[inline(always)]
    fn within(&self, steps: u64, values: usize) -> bool {
        #[cfg(test)]
        let steps = match self.mutant {
            Some(ProductionMutant::FusedPastLimit) => 1,
            _ => steps,
        };
        #[cfg(test)]
        let values = match self.mutant {
            Some(ProductionMutant::FusedRoom) => values - 1,
            _ => values,
        };
        #[cfg(test)]
        let grown = match self.mutant {
            Some(ProductionMutant::FusedGrowth) => 0,
            _ => values,
        };
        #[cfg(not(test))]
        let grown = values;
        // `run` has checked that one more is.
        self.max_steps - self.cost.steps >= steps
            && self.stack.len() + self.dips.len() + values <= self.max_stack
            && self.stack.capacity() - self.stack.len() >= grown
    }

    /// Whether there is room for one more frame, without growing the vector.
    #[inline(always)]
    fn frame_fits(&self) -> bool {
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::FusedFrames) {
            return self.frames.len() < self.frames.capacity();
        }
        self.frames.len() + 1 < self.max_frames && self.frames.len() < self.frames.capacity()
    }

    /// `enter_quote` for a quotation literal without captures.
    #[inline(always)]
    fn enter_literal(&mut self, id: u32, tail: bool, flags: u8) {
        let range = &self.code.ranges[self.code.quotes[id as usize].range as usize];
        let frame = ProdFrame {
            pc: range.start,
            start: range.start,
            end: range.end,
            word: self.current.word,
            segment: 0,
            flags,
            quote: None,
        };
        self.push_frame(frame, tail);
    }
}
