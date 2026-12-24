///|
pub fn Module::alloc_register(self : Module) -> Unit raise MIRError {
  for func in self.functions.values() {
    func.alloc_register()
  }
}

///|
pub fn Function::alloc_register(self : Function) -> Unit raise MIRError {
  // Step 1. Liveness Analysis
  self.live_analysis()
  //if self.name == "analyze_float_bits" {
  //  println("============== After liveness analysis ==============")
  //  println(self)
  //}

  // Step 2. Build the interference graph.
  let interf_graph = self.build_interference_graph()

  // Step 2. Build the Preference List
  let pref_list = self.build_preference_list()

  // Step 3. Graph Coloring, get a replacement map
  let (replacement_map, spilled_count) = interf_graph.coloring(pref_list)
  if spilled_count != self.spilled_count {
    // Record the new spill count so the next round starts its
    // fresh spill slots at this offset instead of re-spilling
    // from slot 0. Without the write-back every round re-spills
    // from slot 0 and the retry loop never terminates on
    // spill-heavy functions. (Frame space for the spill slots is
    // accounted separately in post_ra, via spilled_count, so
    // reg_stack_size must stay reserved for reg_stack slots only.)
    self.spilled_count = spilled_count
  }
  // spilled_count was written back above, so this comparison is
  // always false; only a non-empty replacement map drives a rewrite.
  let need_rewrite = !replacement_map.is_empty()

  // Step 4. If replacement map is not empty:
  // rewrite the function, legalize, then back to Step 1,
  // otherwise we're done.
  if need_rewrite {
    self.rewrite_by_replacement_map(replacement_map)
    self.legalize()
    self.alloc_register()
  }
}

//
// This Will clear live in and live out.

///|
pub fn Function::rewrite_by_replacement_map(
  self : Function,
  replacement_map : Map[Operand, Operand],
) -> Unit raise MIRError {
  self.body.each(bb => bb.rewrite_by_replacement_map(replacement_map))
}

// This Will clear live in and live out.

///|
pub fn BasicBlock::rewrite_by_replacement_map(
  self : BasicBlock,
  replacement_map : Map[Operand, Operand],
) -> Unit raise MIRError {
  // Rewriting a spilled register use to a `Mem` operand is only
  // valid when the `Mem` denotes a direct stack address. For an
  // address use (`IRegister` in load/store/call position) or a
  // `Mem(base, offset)` whose base register was spilled, a plain
  // substitution would make the instruction read/write the spill
  // slot itself instead of the address it holds. Reload those
  // addresses first, into a reserved keeped temporary (never a
  // colorable vreg: after a rewrite, live_in/live_out can cover
  // every colorable register, so a fresh vreg would spill again
  // and the retry loop would never terminate). A fresh vreg is
  // used only when the instruction itself already uses a keeped
  // temporary, in which case the reload cannot clobber it.
  let builder = IRBuilder::new(self.parent, self)
  let (keep1, keep2) = self.parent.keeped_treg2()
  let new_insts : Array[Instruction] = Array::new()
  let uses_keeped = fn(inst : Instruction) -> Array[IRegister] {
    let all = inst.defs + inst.uses
    let used : Array[IRegister] = []
    if all.contains(IRegister(keep1)) {
      used.push(keep1)
    }
    if all.contains(IRegister(keep2)) {
      used.push(keep2)
    }
    used
  }
  // `reload_used` holds the keeped temps already assigned as
  // reload destinations for this instruction: two reloads (e.g.
  // an IStore whose address and value were both spilled) must
  // not share a temp, or the second reload clobbers the first.
  let reload_addr = fn(
    inst : Instruction,
    reload_used : Array[IRegister],
  ) -> IRegister {
    let used = uses_keeped(inst) + reload_used
    if !used.contains(keep1) {
      keep1
    } else if !used.contains(keep2) {
      keep2
    } else {
      self.parent.new_virtual_reg()
    }
  }
  for inst in self.insts {
    let reload_used : Array[IRegister] = []
    for idx in 0..<inst.defs.length() {
      match inst.defs[idx] {
        Mem(r, offset) =>
          match replacement_map.get(IRegister(r)) {
            Some(Mem(base, spill_offset)) =>
              if base is FramePtrPrim {
                let dst = reload_addr(inst, reload_used)
                reload_used.push(dst)
                new_insts.push(
                  builder.build_loadi(64, dst~, base~, offset=spill_offset),
                )
                inst.defs[idx] = Mem(dst, offset)
              }
            _ => ()
          }
        _ => ()
      }
    }
    for idx in 0..<inst.uses.length() {
      match inst.uses[idx] {
        IRegister(r) =>
          match replacement_map.get(IRegister(r)) {
            Some(Mem(base, offset)) =>
              if base is FramePtrPrim {
                let dst = reload_addr(inst, reload_used)
                reload_used.push(dst)
                new_insts.push(builder.build_loadi(64, dst~, base~, offset~))
                inst.uses[idx] = IRegister(dst)
              }
            _ => ()
          }
        Mem(r, offset) =>
          match replacement_map.get(IRegister(r)) {
            Some(Mem(base, spill_offset)) =>
              if base is FramePtrPrim {
                let dst = reload_addr(inst, reload_used)
                reload_used.push(dst)
                new_insts.push(
                  builder.build_loadi(64, dst~, base~, offset=spill_offset),
                )
                inst.uses[idx] = Mem(dst, offset)
              }
            _ => ()
          }
        _ => ()
      }
    }
    new_insts.push(inst)
  }
  self.insts = new_insts
  self.insts.each(inst => inst.rewrite_by_replacement_map(replacement_map))
  self.live_in.clear()
  self.live_out.clear()
}

// This Will clear live in and live out.

///|
pub fn Instruction::rewrite_by_replacement_map(
  self : Instruction,
  replacement_map : Map[Operand, Operand],
) -> Unit {
  fn rewrite_mem_base(op : Operand) -> Operand {
    match op {
      Mem(base, offset) =>
        match replacement_map.get(IRegister(base)) {
          Some(IRegister(new_base)) => Mem(new_base, offset)
          // A spilled base (`Some(Mem(...))`) is handled by the
          // caller (`BasicBlock::rewrite_by_replacement_map`),
          // which reloads the address into a fresh vreg first:
          // composing the spill slot with the original offset
          // would address the spill slot itself, not the value
          // stored in it.
          _ => op
        }
      _ => op
    }
  }
  for i, def in self.defs {
    match def {
      Mem(_, _) => self.defs[i] = rewrite_mem_base(def)
      _ => if replacement_map.get(def) is Some(repl) { self.defs[i] = repl }
    }
  }
  for i, use_ in self.uses {
    match use_ {
      Mem(_, _) => self.uses[i] = rewrite_mem_base(use_)
      _ => if replacement_map.get(use_) is Some(repl) { self.uses[i] = repl }
    }
  }
  self.live_in.clear()
  self.live_out.clear()
}
