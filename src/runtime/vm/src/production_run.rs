// The production executor's dispatch loop. Every instruction follows the
// conformance executor's order: the step limit (its fuel check), then
// validation, then the charge, then the effect. A validation failure is not
// charged and leaves the stack untouched; a fault after the charge reports
// the stack the conformance executor reports at that point (`step` and
// `run_primitive` in `execute.rs` and `validation.rs`).

/// `COMPOSE`: adds the right quotation to `composed`, the left one. Its captures
/// follow the left one's, and its segments read them from there on. Without the
/// memory for it, both stay as they were.
fn compose(composed: &mut Rc<DynQuote>, right: &mut Rc<DynQuote>) -> Result<(), VmError> {
    let (segments, captures) = (right.segments.len(), right.captures.len());
    // A frame and a segment number both with 32 bits.
    if u32::try_from(composed.segments.len() + segments).is_err()
        || u32::try_from(composed.captures.len() + captures).is_err()
    {
        return Err(VmError::AllocationFailure);
    }
    if Rc::get_mut(composed).is_none() {
        *composed = Rc::new(composed.copied(segments, captures)?);
    }
    let left = Rc::make_mut(composed);
    reserve(&mut left.segments, segments)?;
    reserve(&mut left.captures, captures)?;
    let offset = left.captures.len() as u32;
    left.segments
        .extend(right.segments.iter().map(|segment| Segment {
            range: segment.range,
            base: segment.base + offset,
        }));
    left.linear |= right.linear;
    match Rc::get_mut(right) {
        Some(right) => left.captures.append(&mut right.captures),
        None => left.captures.extend(right.captures.iter().cloned()),
    }
    Ok(())
}

impl ProdMachine<'_, '_> {
    /// Runs to the end. Every `STEPS_BETWEEN` steps it makes sure that memory is left
    /// (`memory.rs`), and every `STEPS_BETWEEN_PAUSES` it frees some of what waits and has
    /// the allocator join what the steps have freed (`garbage.rs`).
    fn run(&mut self) -> Result<(), Halt> {
        let mut check = 0;
        loop {
            #[cfg(feature = "steptime")]
            let clock = std::time::Instant::now();
            if self.cost.steps >= check {
                memory_left().map_err(|error| self.trap(error))?;
                check = self.cost.steps.saturating_add(STEPS_BETWEEN);
            }
            pay(UNITS_AT_PAUSE);
            #[cfg(test)]
            note_unjoined(0);
            if !has(Defect::PauseNeverJoins) {
                join_freed();
            }
            let next = self.cost.steps.saturating_add(STEPS_BETWEEN_PAUSES);
            self.pause = next.min(self.max_steps);
            #[cfg(feature = "steptime")]
            step_times::note(self.cost.steps, "pause", clock, None);
            #[cfg(test)]
            step_worked(self.cost.steps);
            match self.run_to_pause() {
                Err(Halt::Limit(ProductionLimit::Steps)) if self.pause < self.max_steps => {}
                ended => return ended,
            }
        }
    }

    /// Runs to the end or to `pause`, which it reports as the step limit.
    fn run_to_pause(&mut self) -> Result<(), Halt> {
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
            let instruction = self.code.instrs[self.current.pc as usize];
            #[cfg(test)]
            let checked = self.mutant != Some(ProductionMutant::FastPastLimit)
                || !matches!(instruction, ProdInstr::Fast(..));
            #[cfg(not(test))]
            let checked = true;
            if checked && self.cost.steps >= self.pause {
                return Err(Halt::Limit(ProductionLimit::Steps));
            }
            let before = self.cost.steps;
            #[cfg(feature = "steptime")]
            let faults = step_times::faults(self.kind(instruction));
            #[cfg(feature = "steptime")]
            let clock = std::time::Instant::now();
            let ended = self.step(instruction);
            #[cfg(feature = "steptime")]
            step_times::note(before, self.kind(instruction), clock, faults);
            #[cfg(test)]
            step_worked(before);
            if let Err(halt) = ended {
                self.fault_kernel = self.fault_charge(instruction, before);
                return Err(halt);
            }
        }
    }

    /// The name of an instruction in `step_times`.
    #[cfg(feature = "steptime")]
    fn kind(&self, instruction: ProdInstr) -> &'static str {
        match instruction {
            ProdInstr::Prim(index) | ProdInstr::Fast(_, index) => {
                match self.code.prims[index as usize].definition.key {
                    PrimKey::Seq(SeqOp::Push, _) => "push",
                    PrimKey::Seq(SeqOp::Set, _) => "set",
                    PrimKey::Seq(SeqOp::At, _) => "at",
                    _ => "primitive",
                }
            }
            ProdInstr::Drop => "drop",
            _ => "other",
        }
    }

    /// What `instruction`, which has just stopped the run, was charged to the
    /// kernel cost, given the steps before it. Worked out only here, so that
    /// the loop keeps one number and not the whole cost.
    #[cold]
    #[inline(never)]
    fn fault_charge(&self, instruction: ProdInstr, steps: u64) -> u64 {
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::LostFaultCharge) {
            return 0;
        }
        if self.cost.steps == steps {
            return 0;
        }
        let cost = match instruction {
            ProdInstr::PushCapture { .. } => 0,
            ProdInstr::Prim(index) | ProdInstr::Fast(_, index) => {
                self.code.prims[index as usize].definition.cost
            }
            _ => 1,
        };
        let before = match cost {
            0 => return 0,
            1 => StepCounts { steps, ..self.cost }.report().kernel,
            _ => self.kernel_before,
        };
        self.cost.report().kernel - before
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
            return Err(trap_at(VmError::ResourceFault, None));
        }
        if self.current.flags & RESTORE_DIP != 0 {
            let saved = self
                .dips
                .pop()
                .ok_or_else(|| trap_at(VmError::StackFault, None))?;
            if reserve(&mut self.stack, 1).is_err() {
                self.dips.push(saved);
                #[cfg(test)]
                {
                    self.unlocated_at_end = true;
                }
                return Err(trap_at(VmError::AllocationFailure, None));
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

    /// A copy of the value at `index`, which shares its bytes and captures.
    fn copy(&mut self, index: usize) -> ProdSlot {
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::CopiedBytes)
            && let Some(length) = self.stack[index].data_len()
        {
            let (copy, width) = match &self.stack[index] {
                ProdSlot::Text(bytes) => (ProdSlot::Text(Rc::new(TextBytes::clone(bytes))), 1),
                ProdSlot::Seq(items) => {
                    let width = items.width();
                    (ProdSlot::Seq(Rc::new((**items).clone())), width)
                }
                slot => (slot.clone(), 0),
            };
            self.copied_bytes += (length * width) as u64;
            return copy;
        }
        self.stack[index].clone()
    }

    #[cold]
    #[inline(never)]
    fn trap(&self, error: VmError) -> Halt {
        trap_at(error, Some(self.here()))
    }

    /// Charges one instruction: `cost` to the target total, and to the kernel
    /// total unless `kernel` is false (`PUSH_CAPTURE`, as in `charge`).
    #[inline(always)]
    fn charge(&mut self, cost: u64, kernel: bool) {
        self.cost.steps += 1;
        if !kernel {
            self.cost.free += 1;
        }
        if cost != 1 {
            self.charge_other(cost);
        }
    }

    /// The rest of the charge of a primitive that does not cost one.
    #[cold]
    fn charge_other(&mut self, cost: u64) {
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::LostExtraCost) {
            return;
        }
        let steps = self.cost.steps - 1;
        self.kernel_before = StepCounts { steps, ..self.cost }.report().kernel;
        match cost.checked_sub(1) {
            Some(extra) => self.cost.extra = self.cost.extra.saturating_add(extra),
            None => self.cost.unpriced += 1,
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
            && reserve(&mut self.stack, additional).is_err()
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
        if self.frames.capacity() == self.frames.len() && reserve(&mut self.frames, 1).is_err() {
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
            return Err(trap_at(VmError::ResourceFault, None));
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

    /// Runs one instruction and moves `pc` past it. A control transfer has
    /// already done so in the caller, or replaced the frame. Part of the loop
    /// in `run`, its only caller.
    #[inline(always)]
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
                let copy = self.copy(top);
                self.stack.push(copy);
            }
            ProdInstr::Drop => {
                let top = self.reach(0)?;
                #[cfg(test)]
                if self.mutant == Some(ProductionMutant::SkippedLinearDrop)
                    && self.usage(&self.stack[top]) == Usage::Linear
                {
                    self.current.pc += 1;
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
                let copy = self.copy(index);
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
                return Ok(());
            }
            ProdInstr::Dip => {
                let top = self.reach(1)? + 1;
                self.ensure_quotation(top, VmError::ResourceFault)?;
                self.frame_room()?;
                if reserve(&mut self.dips, 1).is_err() {
                    return Err(self.trap(VmError::AllocationFailure));
                }
                self.charge(1, true);
                let quote = self.pop();
                let protected = self.pop();
                self.dips.push(protected);
                self.enter_quote(quote, false, RESTORE_DIP);
                return Ok(());
            }
            ProdInstr::Compose => self.step_compose()?,
            ProdInstr::Quote => {
                self.reach(0)?;
                self.charge(1, true);
                pay(UNITS_AT_STEP);
                let value = self.pop();
                let linear = self.usage(&value) == Usage::Linear;
                self.stack.push(ProdSlot::Dyn(Rc::new(DynQuote {
                    segments: with_room(Segment {
                        range: QUOTE_RANGE,
                        base: 0,
                    }),
                    captures: with_room(value),
                    linear,
                })));
            }
            ProdInstr::If => return self.step_if(),
            ProdInstr::CallWord(word) => {
                let tail = self.in_tail();
                if !tail {
                    self.frame_room()?;
                }
                self.charge(1, true);
                // The word's entry: one target unit, no kernel cost and no
                // step (`enter_word`).
                self.cost.word_entries += 1;
                self.enter_word(word, tail);
                return Ok(());
            }
            ProdInstr::UnknownWord(name) => {
                self.charge(1, true);
                let name = self.code.names[name as usize].clone();
                return Err(self.trap(VmError::UnknownWord(name)));
            }
            ProdInstr::Prim(index) => self.run_primitive(index)?,
            ProdInstr::Fast(op, index) => {
                if !self.fast_primitive(op, index) {
                    self.fall_back(op, index)?;
                }
            }
            ProdInstr::UnknownPrim(name) => {
                let error = match self.code.unknown.get(name as usize) {
                    Some(key) => VmError::UnknownPrimitive(key.clone()),
                    None => VmError::InvalidPrimitiveTag,
                };
                return Err(self.trap(error));
            }
        }
        self.current.pc += 1;
        Ok(())
    }

    fn push_quote(&mut self, id: u32) -> Result<(), Halt> {
        let Some(quote) = self.code.quotes.get(id as usize) else {
            return Err(self.trap(VmError::StackFault));
        };
        // One that owns a linear value has it as a capture.
        if quote.captured.is_some() {
            return self.push_quote_with_captures(id);
        }
        self.room(1)?;
        self.charge(1, true);
        self.stack.push(ProdSlot::Quote(id));
        Ok(())
    }

    #[inline(never)]
    fn push_quote_with_captures(&mut self, id: u32) -> Result<(), Halt> {
        let Some(quote) = self.code.quotes.get(id as usize) else {
            return Err(self.trap(VmError::StackFault));
        };
        let origin = if let Some(literal) = quote.origin {
            let origin = (self.current.word, self.here_pc(), literal);
            if self.linear_origins.contains(&origin) {
                #[cfg(test)]
                if self.mutant
                    == Some(ProductionMutant::DroppedSiteLocation(
                        ResourceSite::LinearOrigin,
                    ))
                {
                    return Err(trap_at(VmError::ResourceFault, None));
                }
                return Err(self.trap(VmError::ResourceFault));
            }
            Some(origin)
        } else {
            None
        };
        self.room(1)?;
        let slot = self.code.push_quote(id).map_err(|error| self.trap(error))?;
        if let Some(origin) = origin {
            if reserve(&mut self.linear_origins, 1).is_err() {
                return Err(self.trap(VmError::AllocationFailure));
            }
            self.linear_origins.push(origin);
        }
        self.charge(1, true);
        self.stack.push(slot);
        Ok(())
    }

    #[inline(never)]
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
                return Err(trap_at(VmError::ResourceFault, None));
            }
            return Err(self.trap(VmError::ResourceFault));
        }
        #[cfg(test)]
        let last = last || self.mutant == Some(ProductionMutant::AlwaysMove);
        let linear = matches!(slot, ProdSlot::World) || self.usage(slot) == Usage::Linear;
        let moved = last || linear;
        // A linear value is never copied. A quotation that owns one is held
        // once always, so this is a bug in the executor if it is reached, and
        // the run stops rather than go on with two.
        if linear
            && frame
                .quote
                .as_ref()
                .is_some_and(|quote| Rc::strong_count(quote) > 1)
        {
            return Err(self.trap(VmError::ResourceFault));
        }
        self.room(1)?;
        #[cfg(test)]
        let kernel = self.mutant == Some(ProductionMutant::ChargedCapture);
        #[cfg(not(test))]
        let kernel = false;
        self.charge(1, kernel);
        let Some(quote) = self.current.quote.as_mut() else {
            return Err(trap_at(VmError::StackFault, None));
        };
        // A capture leaves its quotation only if nothing else holds the
        // quotation, as for every linear one (above).
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::AlwaysMove) {
            Rc::make_mut(quote);
        }
        let value = match Rc::get_mut(quote) {
            Some(quote) if moved => {
                core::mem::replace(&mut quote.captures[absolute as usize], ProdSlot::Taken)
            }
            _ => quote.captures[absolute as usize].clone(),
        };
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
                return Err(trap_at(VmError::ResourceFault, None));
            }
            return Err(self.trap(VmError::ResourceFault));
        }
        let (branch, other) = if condition {
            (true_branch, false_branch)
        } else {
            (false_branch, true_branch)
        };
        // Both branches usually capture the same locals. The other one goes
        // first, so that the branch that runs holds them alone and can write
        // to them in place.
        #[cfg(test)]
        if self.mutant == Some(ProductionMutant::KeptBranch) {
            self.kept.push(other.clone());
        }
        drop(other);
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

    #[inline(never)]
    fn step_compose(&mut self) -> Result<(), Halt> {
        pay(UNITS_AT_STEP);
        let below = self.reach(1)?;
        self.ensure_quotation(below, VmError::TypeFault)?;
        self.ensure_quotation(below + 1, VmError::TypeFault)?;
        let (right, left) = (self.pop(), self.pop());
        let literal = |slot: &ProdSlot| match slot {
            ProdSlot::Quote(id) => Some(*id),
            _ => None,
        };
        let literals = [literal(&left), literal(&right)];
        let (mut left, mut right) = (self.as_dyn(left), self.as_dyn(right));
        if let Err(error) = compose(&mut left, &mut right) {
            // Both are as they were, and go back.
            for (quote, literal) in [left, right].into_iter().zip(literals) {
                self.stack
                    .push(literal.map_or(ProdSlot::Dyn(quote), ProdSlot::Quote));
            }
            return Err(self.trap(error));
        }
        self.charge(1, true);
        self.stack.push(ProdSlot::Dyn(left));
        Ok(())
    }

    fn as_dyn(&self, slot: ProdSlot) -> Rc<DynQuote> {
        match slot {
            ProdSlot::Dyn(quote) => quote,
            ProdSlot::Quote(id) => {
                let quote = &self.code.quotes[id as usize];
                Rc::new(DynQuote {
                    segments: self.code.segments_of(quote.range, 0),
                    captures: Vec::new(),
                    linear: quote.linear,
                })
            }
            _ => Rc::new(DynQuote {
                segments: Vec::new(),
                captures: Vec::new(),
                linear: false,
            }),
        }
    }

    /// `PRIM`: inputs are validated against the definition, the handler runs
    /// on them, and its outputs are validated, as in `run_primitive` in
    /// `validation.rs`. Instead of copying the whole stack, a handler that
    /// fails is undone from the inputs kept for it, each a reference count,
    /// or ruled out by the definition's guard (`PrimGuard`).
    #[inline(never)]
    fn run_primitive(&mut self, index: u32) -> Result<(), Halt> {
        let prim = Rc::clone(&self.code.prims[index as usize]);
        let prim = &*prim;
        pay(UNITS_AT_STEP);
        let definition = &prim.definition;
        let inputs = definition.input.len();
        let outputs = definition.output.len();
        if self.stack.len() < inputs {
            return Err(self.trap(VmError::StackFault));
        }
        let base = self.stack.len() - inputs;
        for (slot, kind) in self.stack[base..].iter().zip(&definition.input) {
            if !prod_slot_matches_type(slot, kind) {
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
        #[cfg(test)]
        let unguarded = self.mutant == Some(ProductionMutant::UnguardedText)
            && matches!(
                definition.key,
                PrimKey::Text(_) | PrimKey::Eq(DataType::Text)
            );
        #[cfg(not(test))]
        let unguarded = false;
        // A text is one block, so a write copies all of it where it is shared.
        if waits()
            && prim.guard.writes()
            && let Some(ProdSlot::Text(bytes)) = self.stack.get(base)
        {
            settle(|| Rc::strong_count(bytes) > 1, bytes.len());
        }
        let shared = self.stack.get(base).is_some_and(ProdSlot::is_shared);
        if !unguarded {
            self.guard(prim, base)?;
        }
        let keep = prim.guard == PrimGuard::KeepInputs || prim.guard.writes() && shared;
        #[cfg(test)]
        let keep =
            keep && !(self.mutant == Some(ProductionMutant::LostInputs) && prim.guard.writes());
        if !unguarded && keep && reserve(&mut self.undo, inputs).is_err() {
            return Err(self.trap(VmError::AllocationFailure));
        }
        self.charge(definition.cost, true);
        self.cost.primitives += 1;
        if !unguarded && keep {
            self.undo.extend(self.stack[base..].iter().cloned());
        }
        #[cfg(test)]
        let written = (matches!(self.mutant, Some(ProductionMutant::WriteThrough(_)))
            && prim.guard.writes()
            && shared)
            .then(|| self.stack[base].clone());
        let mut context = PrimitiveContext {
            definition,
            types: &self.program.types,
            stack: ContextStack::Production {
                stack: &mut self.stack,
                floor: base,
                copied: &mut self.copied_bytes,
            },
        };
        let result = handler(&mut context).map_err(|error| match error {
            VmError::StackFault
            | VmError::TypeFault
            | VmError::ResourceFault
            | VmError::AllocationFailure => error,
            _ => VmError::PrimitiveFault,
        });
        let result = result.and_then(|()| {
            if self.outputs_valid(prim, base) {
                Ok(())
            } else {
                Err(VmError::PrimitiveFault)
            }
        });
        if let Err(error) = result {
            if prim.guard != PrimGuard::Untaken {
                self.stack.truncate(base);
                self.stack.append(&mut self.undo);
            }
            return Err(self.primitive_trap(error, definition.cost));
        }
        // An input is not kept past its call: the count would make the next
        // write to it copy.
        self.undo.clear();
        #[cfg(test)]
        if let Some(ProductionMutant::WriteThrough(site)) = self.mutant
            && let Some(written) = written
        {
            self.write_through(site, &written);
        }
        Ok(())
    }

    /// `validate_primitive_outputs`: the handler left exactly its outputs
    /// above `base`.
    fn outputs_valid(&self, prim: &ProdPrim, base: usize) -> bool {
        let definition = &prim.definition;
        let outputs = &self.stack[base..];
        outputs.len() == definition.output.len()
            && outputs
                .iter()
                .zip(&definition.output)
                .all(|(slot, kind)| prod_slot_matches_type(slot, kind))
    }

    /// `ProductionMutant::WriteThrough`: the value just written also
    /// replaces the copies at `site` of the value it was made from, on their
    /// own, in a sequence or in a quotation's captures.
    #[cfg(test)]
    fn write_through(&mut self, site: CopySite, written: &ProdSlot) {
        fn same(left: &ProdSlot, right: &ProdSlot) -> bool {
            match (left, right) {
                (ProdSlot::Text(left), ProdSlot::Text(right)) => Rc::ptr_eq(left, right),
                (ProdSlot::Seq(left), ProdSlot::Seq(right)) => Rc::ptr_eq(left, right),
                (ProdSlot::Node(left), ProdSlot::Node(right)) => Rc::ptr_eq(left, right),
                _ => false,
            }
        }
        fn replace(slot: &mut ProdSlot, old: &ProdSlot, new: &ProdSlot) {
            if same(slot, old) {
                *slot = new.clone();
                return;
            }
            match slot {
                ProdSlot::Seq(items) => {
                    if let ProdSeq::Items { items, .. } = Rc::make_mut(items) {
                        items.each_mut(|item| replace(item, old, new));
                    }
                }
                ProdSlot::Node(node) => {
                    for field in &mut Rc::make_mut(node).fields {
                        replace(field, old, new);
                    }
                }
                ProdSlot::Dyn(quote) => {
                    for slot in &mut Rc::make_mut(quote).captures {
                        replace(slot, old, new);
                    }
                }
                _ => {}
            }
        }
        let Some(new) = self.stack.last().cloned() else {
            return;
        };
        match site {
            CopySite::Stack => self
                .stack
                .iter_mut()
                .for_each(|slot| replace(slot, written, &new)),
            CopySite::Dips => self
                .dips
                .iter_mut()
                .for_each(|slot| replace(slot, written, &new)),
            CopySite::Captures => {
                let frames = self.frames.iter_mut().chain([&mut self.current]);
                for quote in frames.filter_map(|frame| frame.quote.as_mut()) {
                    for slot in &mut Rc::make_mut(quote).captures {
                        replace(slot, written, &new);
                    }
                }
            }
            CopySite::Literals => {
                for slot in &mut self.code.consts {
                    replace(slot, written, &new);
                }
                for quote in &mut self.code.quotes {
                    if let Some(captured) = &mut quote.captured {
                        for slot in &mut Rc::make_mut(captured).captures {
                            replace(slot, written, &new);
                        }
                    }
                }
            }
        }
    }

    /// The trap of a primitive that was charged `cost` and has left its
    /// operands on the stack.
    fn primitive_trap(&mut self, error: VmError, cost: u64) -> Halt {
        if error == VmError::AllocationFailure {
            // The conformance executor rolls an allocation failure back to
            // before the charge.
            self.cost.steps -= 1;
            match cost.checked_sub(1) {
                Some(extra) => self.cost.extra = self.cost.extra.saturating_sub(extra),
                None => self.cost.unpriced -= 1,
            }
            self.cost.primitives -= 1;
        }
        self.trap(error)
    }

    /// The precondition under which a default sequence or text handler
    /// cannot fail after taking its inputs. A failed index or range check is
    /// the handler's own fault, charged, with the stack as it was; a failed
    /// reservation is an allocation failure, not charged. When the first input
    /// is shared, a writing handler makes room in its own copy instead.
    fn guard(&mut self, prim: &ProdPrim, base: usize) -> Result<(), Halt> {
        match prim.guard {
            PrimGuard::Index { writes } => {
                let length = self.stack[base].data_len().unwrap_or(0);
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
                        return Err(trap_at(VmError::PrimitiveFault, None));
                    }
                    return Err(self.trap(VmError::PrimitiveFault));
                }
                if writes
                    && let (ProdSlot::Seq(items), Some(ProdSlot::Int(index))) =
                        (&self.stack[base], self.stack.get(base + 1))
                    && Rc::strong_count(items) == 1
                    && items.write_room(*index as usize).is_err()
                {
                    return Err(self.trap(VmError::AllocationFailure));
                }
            }
            PrimGuard::Reserve => {
                if self.stack[base].grow(1).is_err() {
                    return Err(self.trap(VmError::AllocationFailure));
                }
            }
            PrimGuard::Range => {
                let length = self.stack[base].data_len().unwrap_or(0);
                let bound = |slot: Option<&ProdSlot>| match slot {
                    Some(ProdSlot::Int(value)) => usize::try_from(*value).ok(),
                    _ => None,
                };
                let start = bound(self.stack.get(base + 1));
                let end = bound(self.stack.get(base + 2));
                let Some((start, end)) = start
                    .zip(end)
                    .filter(|(start, end)| start <= end && *end <= length)
                else {
                    self.charge(prim.definition.cost, true);
                    self.cost.primitives += 1;
                    #[cfg(test)]
                    if self.mutant == Some(ProductionMutant::DroppedFaultLocation) {
                        return Err(trap_at(VmError::PrimitiveFault, None));
                    }
                    return Err(self.trap(VmError::PrimitiveFault));
                };
                if let ProdSlot::Seq(items) = &self.stack[base]
                    && Rc::strong_count(items) == 1
                    && items.cut_room(start, end).is_err()
                {
                    return Err(self.trap(VmError::AllocationFailure));
                }
            }
            PrimGuard::Case { case, .. } => {
                if !matches!(&self.stack[base], ProdSlot::Node(node) if node.case == case) {
                    self.charge(prim.definition.cost, true);
                    self.cost.primitives += 1;
                    #[cfg(test)]
                    if self.mutant == Some(ProductionMutant::DroppedFaultLocation) {
                        return Err(trap_at(VmError::PrimitiveFault, None));
                    }
                    return Err(self.trap(VmError::PrimitiveFault));
                }
            }
            PrimGuard::Append => {
                let upper = self
                    .stack
                    .get(base + 1)
                    .and_then(ProdSlot::data_len)
                    .unwrap_or(0);
                if self.stack[base].grow(upper).is_err() {
                    return Err(self.trap(VmError::AllocationFailure));
                }
            }
            PrimGuard::Infallible | PrimGuard::KeepInputs | PrimGuard::Untaken => {}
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

fn prod_slot_matches_type(slot: &ProdSlot, kind: &PrimitiveType) -> bool {
    match kind {
        PrimitiveType::Data(data_type) => slot.has_type(data_type),
        PrimitiveType::World => matches!(slot, ProdSlot::World),
    }
}

/// `value` alone, with room for the three more that the first growth of a
/// vector would give: a quotation built by `QUOTE` is usually composed next.
fn with_room<T>(value: T) -> Vec<T> {
    let mut values = Vec::with_capacity(SHORT_LIST);
    values.push(value);
    values
}
