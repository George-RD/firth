// The production executor's dispatch loop. Every instruction follows the
// conformance executor's order: the step limit (its fuel check), then
// validation, then the charge, then the effect. A validation failure is not
// charged and leaves the stack untouched; a fault after the charge reports
// the stack the conformance executor reports at that point (`step` and
// `run_primitive` in `execute.rs` and `validation.rs`).

impl ProdMachine<'_, '_> {
    fn run(&mut self) -> Result<(), Halt> {
        loop {
            if self.current.pc == self.current.end {
                if self.next_segment() {
                    continue;
                }
                if !self.leave_frame()? {
                    return Ok(());
                }
                continue;
            }
            if self.cost.steps >= self.max_steps {
                return Err(Halt::Limit(ProductionLimit::Steps));
            }
            let instruction = self.code.instrs[self.current.pc as usize];
            self.step(instruction)?;
            // A control transfer has already moved `pc` past itself in the
            // caller, or replaced the frame.
            if !matches!(
                instruction,
                ProdInstr::Call | ProdInstr::Dip | ProdInstr::If | ProdInstr::CallWord(_)
            ) {
                self.current.pc += 1;
            }
        }
    }

    /// Moves a composed quotation on to its next segment, if it has one.
    fn next_segment(&mut self) -> bool {
        let frame = &mut self.current;
        let Some(quote) = frame.quote.as_ref() else {
            return false;
        };
        let next = frame.segment as usize + 1;
        let Some(segment) = quote.segments.get(next) else {
            return false;
        };
        let range = &self.code.ranges[segment.range as usize];
        frame.segment = next as u32;
        frame.pc = range.start;
        frame.start = range.start;
        frame.end = range.end;
        true
    }

    /// Ends the current frame: checks that a quotation owning linear
    /// captures consumed them (`ensure_captures_consumed`), restores a
    /// value set aside by `dip`, and resumes the caller. Returns `false` when
    /// the root frame has ended.
    fn leave_frame(&mut self) -> Result<bool, Halt> {
        if self.current.flags & CHECK_LINEAR != 0
            && let Some(quote) = self.current.quote.as_ref()
            && quote
                .captures
                .iter()
                .any(|slot| self.program.slot_usage(&self.code, slot) == Usage::Linear)
        {
            #[cfg(test)]
            {
                self.unlocated_at_end = true;
            }
            return Err(Halt::Trap(VmError::ResourceFault, None));
        }
        if self.current.flags & RESTORE_DIP != 0 {
            let saved = self
                .dips
                .pop()
                .ok_or(Halt::Trap(VmError::StackFault, None))?;
            if self.stack.try_reserve(1).is_err() {
                self.dips.push(saved);
                #[cfg(test)]
                {
                    self.unlocated_at_end = true;
                }
                return Err(Halt::Trap(VmError::AllocationFailure, None));
            }
            self.stack.push(saved);
        }
        match self.frames.pop() {
            Some(caller) => {
                self.current = caller;
                Ok(true)
            }
            None => Ok(false),
        }
    }

    /// The location of the instruction at the current `pc`, as the
    /// conformance executor names it: the attributed word and the index in
    /// the code vector the frame runs (for a composed quotation, the index in
    /// the composed code).
    fn here(&self) -> TrapLocation {
        TrapLocation {
            word: self.program.words[self.current.word as usize].name.clone(),
            pc: self.here_pc(),
            image_version: self.program.image_version,
        }
    }

    /// The `pc` part of `here`, without building the location.
    fn here_pc(&self) -> usize {
        let frame = &self.current;
        let mut pc = (frame.pc - frame.start) as usize;
        if let Some(quote) = frame.quote.as_ref() {
            for segment in &quote.segments[..frame.segment as usize] {
                let range = &self.code.ranges[segment.range as usize];
                pc += (range.end - range.start) as usize;
            }
        }
        pc
    }

    /// Counts the sequence and byte payload a copy of `slot` duplicated
    /// (`ProductionReport::copied_bytes`).
    fn copied(&mut self, slot: &ProdSlot) {
        self.copied_bytes = self.copied_bytes.saturating_add(payload_bytes(slot));
    }

    fn trap(&self, error: VmError) -> Halt {
        Halt::Trap(error, Some(self.here()))
    }

    /// Charges one instruction: `cost` to the target total, and to the kernel
    /// total unless `kernel` is false (`PUSH_CAPTURE`, as in `charge`).
    #[inline(always)]
    fn charge(&mut self, cost: u64, kernel: bool) {
        self.cost.steps += 1;
        self.cost.total = self.cost.total.saturating_add(cost);
        if kernel {
            self.cost.kernel = self.cost.kernel.saturating_add(cost);
        }
    }

    /// Makes room for `additional` more values before anything is changed:
    /// a stop at the stack limit, or an allocation failure, leaves the stack
    /// as it was before the instruction.
    #[inline(always)]
    fn room(&mut self, additional: usize) -> Result<(), Halt> {
        if self.stack.len() + self.dips.len() + additional > self.max_stack {
            return Err(Halt::Limit(ProductionLimit::Stack));
        }
        if self.stack.capacity() - self.stack.len() < additional
            && self.stack.try_reserve(additional).is_err()
        {
            return Err(self.trap(VmError::AllocationFailure));
        }
        Ok(())
    }

    /// Makes room for one more frame, before the instruction is charged.
    fn frame_room(&mut self) -> Result<(), Halt> {
        if self.frames.len() + 1 >= self.max_frames {
            return Err(Halt::Limit(ProductionLimit::Frames));
        }
        if self.frames.capacity() == self.frames.len() && self.frames.try_reserve(1).is_err() {
            return Err(self.trap(VmError::AllocationFailure));
        }
        Ok(())
    }

    fn usage(&self, slot: &ProdSlot) -> Usage {
        self.program.slot_usage(&self.code, slot)
    }

    /// Whether the instruction at the current `pc` is in tail position: the
    /// last of a frame that owns no linear captures (`run_frame`'s
    /// `allow_tail && pc == last`).
    fn in_tail(&self) -> bool {
        let frame = &self.current;
        #[cfg(test)]
        let checked = self.mutant == Some(ProductionMutant::TailOutOfLinear)
            || frame.flags & CHECK_LINEAR == 0;
        #[cfg(not(test))]
        let checked = frame.flags & CHECK_LINEAR == 0;
        frame.pc + 1 == frame.end
            && checked
            && frame
                .quote
                .as_ref()
                .is_none_or(|quote| frame.segment as usize + 1 == quote.segments.len())
    }

    /// The stack index `depth` values below the top.
    fn reach(&self, depth: u32) -> Result<usize, Halt> {
        self.stack
            .len()
            .checked_sub(depth as usize)
            .and_then(|above| above.checked_sub(1))
            .ok_or_else(|| self.trap(VmError::StackFault))
    }

    /// Validation shared by `DUP`, `DROP` and `PICK`: the value must be one
    /// that may be copied or discarded.
    fn ensure_many(&self, index: usize) -> Result<(), Halt> {
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::DroppedResourceLocation)
            && (matches!(self.stack[index], ProdSlot::World)
                || self.usage(&self.stack[index]) == Usage::Linear)
        {
            return Err(Halt::Trap(VmError::ResourceFault, None));
        }
        match &self.stack[index] {
            ProdSlot::World => Err(self.trap(VmError::ResourceFault)),
            slot if self.usage(slot) == Usage::Linear => Err(self.trap(VmError::ResourceFault)),
            _ => Ok(()),
        }
    }

    /// Validation of a quotation operand: a quotation, or a type fault, or a
    /// resource fault for the World marker (as `pop_quotation`).
    fn ensure_quotation(&self, index: usize, world_fault: VmError) -> Result<(), Halt> {
        match &self.stack[index] {
            ProdSlot::Quote(_) | ProdSlot::Dyn(_) => Ok(()),
            ProdSlot::World => Err(self.trap(world_fault)),
            _ => Err(self.trap(VmError::TypeFault)),
        }
    }

    fn pop(&mut self) -> ProdSlot {
        // Every caller has validated the depth first.
        self.stack.pop().unwrap_or(ProdSlot::Taken)
    }

    fn step(&mut self, instruction: ProdInstr) -> Result<(), Halt> {
        match instruction {
            ProdInstr::PushInt(value) => {
                self.room(1)?;
                self.charge(1, true);
                self.stack.push(ProdSlot::Int(value));
            }
            ProdInstr::PushBool(value) => {
                self.room(1)?;
                self.charge(1, true);
                self.stack.push(ProdSlot::Bool(value));
            }
            ProdInstr::PushConst(index) => {
                let Some(value) = self.code.consts.get(index as usize) else {
                    return Err(self.trap(VmError::InvalidLiteralEncoding));
                };
                let value = value.clone();
                self.copied(&value);
                self.room(1)?;
                self.charge(1, true);
                self.stack.push(value);
            }
            ProdInstr::PushQuote(id) => self.push_quote(id)?,
            ProdInstr::PushCapture { index, last } => self.push_capture(index, last)?,
            ProdInstr::Dup => {
                let top = self.reach(0)?;
                self.ensure_many(top)?;
                self.room(1)?;
                self.charge(1, true);
                let copy = self.stack[top].clone();
                self.copied(&copy);
                self.stack.push(copy);
            }
            ProdInstr::Drop => {
                let top = self.reach(0)?;
                #[cfg(test)]
                if self.mutant == Some(ProductionMutant::SkippedLinearDrop)
                    && self.usage(&self.stack[top]) == Usage::Linear
                {
                    return Ok(());
                }
                self.ensure_many(top)?;
                self.charge(1, true);
                self.stack.pop();
            }
            ProdInstr::Swap => {
                let below = self.reach(1)?;
                self.charge(1, true);
                self.stack.swap(below, below + 1);
            }
            ProdInstr::Pick(depth) => {
                let index = self.reach(depth)?;
                self.ensure_many(index)?;
                self.room(1)?;
                self.charge(1, true);
                let copy = self.stack[index].clone();
                self.copied(&copy);
                self.stack.push(copy);
            }
            ProdInstr::Roll(depth) => {
                let index = self.reach(depth)?;
                self.charge(1, true);
                #[cfg(test)]
                let index = if self.mutant == Some(ProductionMutant::ShallowRoll) {
                    (index + 1).min(self.stack.len() - 1)
                } else {
                    index
                };
                let moved = self.stack.remove(index);
                self.stack.push(moved);
            }
            ProdInstr::Call => {
                let top = self.reach(0)?;
                self.ensure_quotation(top, VmError::ResourceFault)?;
                let tail = self.in_tail() && self.usage(&self.stack[top]) == Usage::Many;
                if !tail {
                    self.frame_room()?;
                }
                self.charge(1, true);
                let quote = self.pop();
                self.enter_quote(quote, tail, 0);
            }
            ProdInstr::Dip => {
                let top = self.reach(1)? + 1;
                self.ensure_quotation(top, VmError::ResourceFault)?;
                self.frame_room()?;
                if self.dips.try_reserve(1).is_err() {
                    return Err(self.trap(VmError::AllocationFailure));
                }
                self.charge(1, true);
                let quote = self.pop();
                let protected = self.pop();
                self.dips.push(protected);
                self.enter_quote(quote, false, RESTORE_DIP);
            }
            ProdInstr::Compose => {
                let below = self.reach(1)?;
                self.ensure_quotation(below, VmError::TypeFault)?;
                self.ensure_quotation(below + 1, VmError::TypeFault)?;
                self.charge(1, true);
                let right = self.pop();
                let left = self.pop();
                let composed = self.compose(left, right);
                self.stack.push(composed);
            }
            ProdInstr::Quote => {
                self.reach(0)?;
                self.charge(1, true);
                let value = self.pop();
                let linear = self.usage(&value) == Usage::Linear;
                self.stack.push(ProdSlot::Dyn(Box::new(DynQuote {
                    segments: vec![Segment {
                        range: QUOTE_RANGE,
                        base: 0,
                    }],
                    captures: vec![value],
                    linear,
                })));
            }
            ProdInstr::If => self.step_if()?,
            ProdInstr::CallWord(word) => {
                let tail = self.in_tail();
                if !tail {
                    self.frame_room()?;
                }
                self.charge(1, true);
                // The word's entry: one target unit, no kernel cost and no
                // step (`enter_word`).
                self.cost.total = self.cost.total.saturating_add(1);
                self.cost.word_entries += 1;
                self.enter_word(word, tail);
            }
            ProdInstr::UnknownWord(name) => {
                self.charge(1, true);
                let name = self.code.names[name as usize].clone();
                return Err(self.trap(VmError::UnknownWord(name)));
            }
            ProdInstr::Prim(index) => self.run_primitive(index)?,
            ProdInstr::UnknownPrim(name) => {
                let name = self.code.names[name as usize].clone();
                return Err(self.trap(VmError::UnknownPrimitive(name)));
            }
        }
        Ok(())
    }

    fn push_quote(&mut self, id: u32) -> Result<(), Halt> {
        let Some(quote) = self.code.quotes.get(id as usize) else {
            return Err(self.trap(VmError::StackFault));
        };
        let origin = if quote.linear {
            let origin = (
                self.current.word,
                self.here_pc(),
                canonical_code(&quote.value.code),
            );
            if self.linear_origins.contains(&origin) {
                #[cfg(test)]
                if self.mutant
                    == Some(ProductionMutant::DroppedSiteLocation(
                        ResourceSite::LinearOrigin,
                    ))
                {
                    return Err(Halt::Trap(VmError::ResourceFault, None));
                }
                return Err(self.trap(VmError::ResourceFault));
            }
            Some(origin)
        } else {
            None
        };
        self.room(1)?;
        if let Some(origin) = origin {
            if self.linear_origins.try_reserve(1).is_err() {
                return Err(self.trap(VmError::AllocationFailure));
            }
            self.linear_origins.push(origin);
        }
        self.charge(1, true);
        let slot = self.code.push_quote(id);
        self.copied(&slot);
        self.stack.push(slot);
        Ok(())
    }

    fn push_capture(&mut self, index: u32, last: bool) -> Result<(), Halt> {
        let frame = &self.current;
        let absolute = frame.quote.as_ref().and_then(|quote| {
            let base = quote.segments.get(frame.segment as usize)?.base;
            let absolute = base.checked_add(index)?;
            quote
                .captures
                .get(absolute as usize)
                .map(|slot| (absolute, slot))
        });
        let Some((absolute, slot)) = absolute else {
            let reported = frame
                .quote
                .as_ref()
                .and_then(|quote| quote.segments.get(frame.segment as usize))
                .map_or(u64::from(index), |segment| {
                    u64::from(segment.base) + u64::from(index)
                });
            return Err(self.trap(VmError::InvalidCaptureIndex(reported)));
        };
        if matches!(slot, ProdSlot::Taken) {
            #[cfg(test)]
            if self.mutant
                == Some(ProductionMutant::DroppedSiteLocation(
                    ResourceSite::TakenCapture,
                ))
            {
                return Err(Halt::Trap(VmError::ResourceFault, None));
            }
            return Err(self.trap(VmError::ResourceFault));
        }
        #[cfg(test)]
        let last = last || self.mutant == Some(ProductionMutant::AlwaysMove);
        let moved = last || matches!(slot, ProdSlot::World) || self.usage(slot) == Usage::Linear;
        self.room(1)?;
        #[cfg(test)]
        let kernel = self.mutant == Some(ProductionMutant::ChargedCapture);
        #[cfg(not(test))]
        let kernel = false;
        self.charge(1, kernel);
        let Some(quote) = self.current.quote.as_mut() else {
            return Err(Halt::Trap(VmError::StackFault, None));
        };
        let slot = &mut quote.captures[absolute as usize];
        let value = if moved {
            core::mem::replace(slot, ProdSlot::Taken)
        } else {
            slot.clone()
        };
        if !moved {
            self.copied(&value);
        }
        self.stack.push(value);
        Ok(())
    }

    /// `IF`: the stack is validated, charged, and then the condition and both
    /// branches are taken off it before a linear branch is refused, as in
    /// `take_if_branch`.
    fn step_if(&mut self) -> Result<(), Halt> {
        let condition = self.reach(2)?;
        if !matches!(self.stack[condition], ProdSlot::Bool(_)) {
            return Err(self.trap(VmError::TypeFault));
        }
        self.ensure_quotation(condition + 1, VmError::TypeFault)?;
        self.ensure_quotation(condition + 2, VmError::TypeFault)?;
        let tail = self.in_tail();
        if !tail {
            self.frame_room()?;
        }
        self.charge(1, true);
        let false_branch = self.pop();
        let true_branch = self.pop();
        let condition = matches!(self.pop(), ProdSlot::Bool(true));
        // Both branches must be many, whichever is selected (kernel spec).
        let linear =
            self.usage(&true_branch) == Usage::Linear || self.usage(&false_branch) == Usage::Linear;
        #[cfg(test)]
        let linear = if self.mutant == Some(ProductionMutant::SelectedBranchOnly) {
            self.usage(if condition {
                &true_branch
            } else {
                &false_branch
            }) == Usage::Linear
        } else {
            linear
        };
        if linear {
            #[cfg(test)]
            if self.mutant
                == Some(ProductionMutant::DroppedSiteLocation(
                    ResourceSite::LinearIf,
                ))
            {
                return Err(Halt::Trap(VmError::ResourceFault, None));
            }
            return Err(self.trap(VmError::ResourceFault));
        }
        let branch = if condition { true_branch } else { false_branch };
        self.enter_quote(branch, tail, 0);
        Ok(())
    }

    /// Enters a quotation, replacing the current frame when `tail`. The new
    /// frame keeps the attributed word. A replaced frame passes on a pending
    /// `dip` restore, which is all a tail-position frame can still owe.
    fn enter_quote(&mut self, quote: ProdSlot, tail: bool, flags: u8) {
        let word = self.current.word;
        let frame = match quote {
            ProdSlot::Quote(id) => {
                let range = &self.code.ranges[self.code.quotes[id as usize].range as usize];
                ProdFrame {
                    pc: range.start,
                    start: range.start,
                    end: range.end,
                    word,
                    segment: 0,
                    flags,
                    quote: None,
                }
            }
            ProdSlot::Dyn(quote) => {
                let (start, end) = quote.segments.first().map_or((0, 0), |segment| {
                    let range = &self.code.ranges[segment.range as usize];
                    (range.start, range.end)
                });
                let linear = if quote.linear { CHECK_LINEAR } else { 0 };
                ProdFrame {
                    pc: start,
                    start,
                    end,
                    word,
                    segment: 0,
                    flags: flags | linear,
                    quote: Some(quote),
                }
            }
            // Every caller has validated a quotation operand.
            _ => return,
        };
        self.push_frame(frame, tail);
    }

    fn enter_word(&mut self, word: u32, tail: bool) {
        let range = &self.code.ranges[self.program.words[word as usize].range as usize];
        let frame = ProdFrame {
            pc: range.start,
            start: range.start,
            end: range.end,
            word,
            segment: 0,
            flags: 0,
            quote: None,
        };
        self.push_frame(frame, tail);
    }

    /// Makes `frame` the running frame: in place of the current one for a
    /// tail transfer, otherwise above it (`frame_room` reserved the slot).
    fn push_frame(&mut self, mut frame: ProdFrame, tail: bool) {
        if tail {
            #[cfg(test)]
            let keep = self.mutant != Some(ProductionMutant::DroppedDipRestore);
            #[cfg(not(test))]
            let keep = true;
            if keep {
                frame.flags |= self.current.flags & RESTORE_DIP;
            }
            self.current = frame;
        } else {
            self.current.pc += 1;
            let caller = core::mem::replace(&mut self.current, frame);
            self.frames.push(caller);
        }
    }

    /// `COMPOSE`: the right quotation's captures follow the left one's, and
    /// its segments read them from there on.
    fn compose(&mut self, left: ProdSlot, right: ProdSlot) -> ProdSlot {
        let (mut left, right) = (self.as_dyn(left), self.as_dyn(right));
        let offset = left.captures.len() as u32;
        left.segments
            .extend(right.segments.iter().map(|segment| Segment {
                range: segment.range,
                base: segment.base + offset,
            }));
        left.captures.extend(right.captures);
        left.linear |= right.linear;
        ProdSlot::Dyn(left)
    }

    fn as_dyn(&self, slot: ProdSlot) -> Box<DynQuote> {
        match slot {
            ProdSlot::Dyn(quote) => quote,
            ProdSlot::Quote(id) => {
                let quote = &self.code.quotes[id as usize];
                Box::new(DynQuote {
                    segments: self.code.segments_of(quote.range, 0),
                    captures: Vec::new(),
                    linear: quote.linear,
                })
            }
            _ => Box::new(DynQuote {
                segments: Vec::new(),
                captures: Vec::new(),
                linear: false,
            }),
        }
    }

    /// `PRIM`: inputs are validated against the definition, the handler runs
    /// on them, and its outputs are validated, as in `run_primitive` in
    /// `validation.rs`. Instead of copying the whole stack, a failing handler
    /// is undone from a copy of its scalar inputs, or prevented by the
    /// definition's guard; only an unknown handler, or `textToBytes` and
    /// `textFromBytes`, with non-scalar inputs has those inputs copied.
    fn run_primitive(&mut self, index: u32) -> Result<(), Halt> {
        let prim = self.program.prims[index as usize];
        let definition = prim.definition;
        let inputs = definition.input.len();
        let outputs = definition.output.len();
        if self.stack.len() < inputs {
            return Err(self.trap(VmError::StackFault));
        }
        let base = self.stack.len() - inputs;
        let mut scalars = true;
        for (offset, usage) in definition.input.iter().enumerate() {
            let slot = &self.stack[base + offset];
            match slot {
                ProdSlot::World if *usage != Usage::Linear => {
                    return Err(self.trap(VmError::TypeFault));
                }
                ProdSlot::World => {}
                slot if self.usage(slot) != *usage => return Err(self.trap(VmError::TypeFault)),
                ProdSlot::Int(_) | ProdSlot::Bool(_) => {}
                _ => scalars = false,
            }
        }
        for (slot, kind) in self.stack[base..].iter().zip(prim.signature.input) {
            if !prod_slot_matches_type(slot, *kind) {
                return Err(self.trap(VmError::TypeFault));
            }
        }
        if outputs > inputs {
            self.room(outputs - inputs)?;
        }
        let handler = match definition.body {
            PrimitiveBody::Pure(handler) => handler,
            PrimitiveBody::Io(op) => {
                self.charge(definition.cost, true);
                self.cost.primitives += 1;
                return run_io(op, &mut self.stack, None, self.host, &mut self.io_ops)
                    .map_err(|error| self.primitive_trap(error, definition.cost));
            }
        };
        let guarded = !scalars && prim.guard != PrimGuard::CopyInputs;
        #[cfg(test)]
        let unguarded = self.mutant == Some(ProductionMutant::UnguardedText)
            && definition.name.starts_with("text");
        #[cfg(not(test))]
        let unguarded = false;
        let guarded = guarded || unguarded;
        if guarded && !unguarded {
            self.guard(&prim, base)?;
        }
        self.charge(definition.cost, true);
        self.cost.primitives += 1;
        self.undo.clear();
        if !guarded {
            // Scalars copy in constant time; anything else is an unknown
            // handler's input, or the input of a text conversion, and is
            // copied in full.
            self.undo.extend(self.stack[base..].iter().cloned());
            for index in 0..self.undo.len() {
                let bytes = payload_bytes(&self.undo[index]);
                self.copied_bytes = self.copied_bytes.saturating_add(bytes);
            }
        }
        self.scratch.clear();
        let mut taken = core::mem::take(&mut self.scratch);
        for slot in self.stack.drain(base..) {
            taken.push(match slot {
                ProdSlot::World => Slot::WorldMarker,
                slot => Slot::Value(self.code.export(slot)),
            });
        }
        let mut context = PrimitiveContext { stack: &mut taken };
        let result = handler(&mut context).map_err(|error| match error {
            VmError::StackFault
            | VmError::TypeFault
            | VmError::ResourceFault
            | VmError::AllocationFailure => error,
            _ => VmError::PrimitiveFault,
        });
        let result = result.and_then(|()| {
            if prim_outputs_valid(self.program, &taken, &prim) {
                Ok(())
            } else {
                Err(VmError::PrimitiveFault)
            }
        });
        if let Err(error) = result {
            self.stack.append(&mut self.undo);
            taken.clear();
            self.scratch = taken;
            return Err(self.primitive_trap(error, definition.cost));
        }
        for slot in taken.drain(..) {
            let slot = match slot {
                Slot::WorldMarker => ProdSlot::World,
                Slot::Value(value) => self.code.import(value, self.program),
            };
            self.stack.push(slot);
        }
        self.scratch = taken;
        // A copied input of an unknown handler is not kept past its call.
        self.undo.clear();
        Ok(())
    }

    /// The trap of a primitive that was charged `cost` and has left its
    /// operands on the stack.
    fn primitive_trap(&mut self, error: VmError, cost: u64) -> Halt {
        if error == VmError::AllocationFailure {
            // The conformance executor rolls an allocation failure back to
            // before the charge.
            self.cost.steps -= 1;
            self.cost.total = self.cost.total.saturating_sub(cost);
            self.cost.kernel = self.cost.kernel.saturating_sub(cost);
            self.cost.primitives -= 1;
        }
        self.trap(error)
    }

    /// The precondition under which a default sequence or text handler
    /// cannot fail after taking its inputs. A failed index or range check is
    /// the handler's own fault, charged, with the stack as it was; a failed
    /// reservation is an allocation failure, not charged.
    fn guard(&mut self, prim: &ProdPrim, base: usize) -> Result<(), Halt> {
        match prim.guard {
            PrimGuard::Index { width } => {
                let length = match &self.stack[base] {
                    ProdSlot::Prim { bytes, .. } => bytes.len() / width,
                    _ => 0,
                };
                let inside = match self.stack.get(base + 1) {
                    Some(ProdSlot::Int(index)) => {
                        usize::try_from(*index).is_ok_and(|index| index < length)
                    }
                    _ => false,
                };
                if !inside {
                    self.charge(prim.definition.cost, true);
                    self.cost.primitives += 1;
                    #[cfg(test)]
                    if self.mutant == Some(ProductionMutant::DroppedFaultLocation) {
                        return Err(Halt::Trap(VmError::PrimitiveFault, None));
                    }
                    return Err(self.trap(VmError::PrimitiveFault));
                }
            }
            PrimGuard::Reserve { bytes } => {
                if let ProdSlot::Prim { bytes: data, .. } = &mut self.stack[base]
                    && data.try_reserve(bytes).is_err()
                {
                    return Err(self.trap(VmError::AllocationFailure));
                }
            }
            PrimGuard::Range => {
                let length = match &self.stack[base] {
                    ProdSlot::Prim { bytes, .. } => bytes.len(),
                    _ => 0,
                };
                let bound = |slot: Option<&ProdSlot>| match slot {
                    Some(ProdSlot::Int(value)) => usize::try_from(*value).ok(),
                    _ => None,
                };
                let start = bound(self.stack.get(base + 1));
                let end = bound(self.stack.get(base + 2));
                let inside = match (start, end) {
                    (Some(start), Some(end)) => start <= end && end <= length,
                    _ => false,
                };
                if !inside {
                    self.charge(prim.definition.cost, true);
                    self.cost.primitives += 1;
                    #[cfg(test)]
                    if self.mutant == Some(ProductionMutant::DroppedFaultLocation) {
                        return Err(Halt::Trap(VmError::PrimitiveFault, None));
                    }
                    return Err(self.trap(VmError::PrimitiveFault));
                }
            }
            PrimGuard::Append => {
                let upper = match self.stack.get(base + 1) {
                    Some(ProdSlot::Prim { bytes, .. }) => bytes.len(),
                    _ => 0,
                };
                if let ProdSlot::Prim { bytes: data, .. } = &mut self.stack[base]
                    && data.try_reserve(upper).is_err()
                {
                    return Err(self.trap(VmError::AllocationFailure));
                }
            }
            PrimGuard::Infallible | PrimGuard::CopyInputs => {}
        }
        Ok(())
    }

    /// The end of a run: a linear value other than the `World` left on the
    /// stack is a resource fault (`terminal_stack`).
    fn terminal(&self) -> ProductionStatus {
        if self
            .stack
            .iter()
            .any(|slot| !matches!(slot, ProdSlot::World) && self.usage(slot) == Usage::Linear)
        {
            ProductionStatus::Trap {
                error: VmError::ResourceFault,
                location: None,
            }
        } else {
            ProductionStatus::Complete
        }
    }
}

fn prod_slot_matches_type(slot: &ProdSlot, kind: PrimitiveType) -> bool {
    match kind {
        PrimitiveType::Int => matches!(slot, ProdSlot::Int(_)),
        PrimitiveType::Bool => matches!(slot, ProdSlot::Bool(_)),
        PrimitiveType::IntSeq => matches!(
            slot,
            ProdSlot::Prim {
                tag: SEQ_INT_TAG,
                ..
            }
        ),
        PrimitiveType::BoolSeq => matches!(
            slot,
            ProdSlot::Prim {
                tag: SEQ_BOOL_TAG,
                ..
            }
        ),
        PrimitiveType::Text => matches!(slot, ProdSlot::Prim { tag: TEXT_TAG, .. }),
        PrimitiveType::Bytes => matches!(slot, ProdSlot::Bytes(_)),
        PrimitiveType::Quotation => matches!(slot, ProdSlot::Quote(_) | ProdSlot::Dyn(_)),
        PrimitiveType::World => matches!(slot, ProdSlot::World),
        PrimitiveType::Any => true,
    }
}

/// `validate_primitive_outputs` over the handler's own outputs.
fn prim_outputs_valid(program: &ProductionProgram, outputs: &[Slot], prim: &ProdPrim) -> bool {
    let definition = &prim.definition;
    if outputs.len() != definition.output.len() {
        return false;
    }
    for (slot, usage) in outputs.iter().zip(definition.output) {
        match (slot, usage) {
            (Slot::WorldMarker, Usage::Linear) => {}
            (Slot::Value(value), expected) if program.value_usage(value) == *expected => {}
            _ => return false,
        }
    }
    outputs
        .iter()
        .zip(prim.signature.output)
        .all(|(slot, kind)| slot_matches_type(slot, *kind))
}

/// The bytes of sequence and byte-string payload in `slot`, captures of a
/// quotation included. Iterative, so a deeply nested quotation is counted
/// without native recursion.
fn payload_bytes(slot: &ProdSlot) -> u64 {
    // Only a composed quotation needs a work list; every other slot is a
    // leaf, so the hot copy instructions (`DUP`, `PICK`) allocate nothing.
    let quote = match slot {
        ProdSlot::Bytes(bytes) | ProdSlot::Prim { bytes, .. } => return bytes.len() as u64,
        ProdSlot::Dyn(quote) => quote,
        ProdSlot::Int(_)
        | ProdSlot::Bool(_)
        | ProdSlot::Quote(_)
        | ProdSlot::World
        | ProdSlot::Taken => return 0,
    };
    let mut total = 0_u64;
    let mut pending: Vec<&ProdSlot> = quote.captures.iter().collect();
    while let Some(slot) = pending.pop() {
        match slot {
            ProdSlot::Bytes(bytes) | ProdSlot::Prim { bytes, .. } => {
                total = total.saturating_add(bytes.len() as u64);
            }
            ProdSlot::Dyn(quote) => pending.extend(quote.captures.iter()),
            ProdSlot::Int(_)
            | ProdSlot::Bool(_)
            | ProdSlot::Quote(_)
            | ProdSlot::World
            | ProdSlot::Taken => {}
        }
    }
    total
}
