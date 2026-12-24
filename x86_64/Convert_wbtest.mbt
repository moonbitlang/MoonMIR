///|
/// End-to-end smoke test for the x86_64 backend: build a
/// MoonLLVM module exercising add, mul, sdiv, srem, alloca,
/// a conditional branch and a call with eight i32 parameters
/// (the 7th and 8th land on the caller's stack), compile it,
/// and print the assembly for assembly/run verification.
///
/// Run with `moon test x86_64` and capture the `println`
/// output; then assemble with `x86_64-linux-gnu-gcc`.
test "x86_64 smoke: add/mul/div/rem/alloca/branch/call" {
  let ctx = @IR.Context::new()
  let mod = ctx.addModule("x86_64_smoke")
  let builder = ctx.createBuilder()
  let i32_t = ctx.getInt32Ty()
  let fty = ctx.getFunctionType(i32_t, [i32_t, i32_t])
  let add_f = mod.addFunction(fty, "add")
  let bb = add_f.addBasicBlock(name="entry")
  builder.setInsertPoint(bb)
  let a = add_f.getArg(0).unwrap()
  let b = add_f.getArg(1).unwrap()
  let sum = builder.createAdd(a, b, name="sum")
  let _ = builder.createRet(sum)

  let fty8 = ctx.getFunctionType(i32_t, [
    i32_t, i32_t, i32_t, i32_t, i32_t, i32_t, i32_t, i32_t,
  ])
  let f = mod.addFunction(fty8, "smoke")
  let entry = f.addBasicBlock(name="entry")
  let then_bb = f.addBasicBlock(name="then_bb")
  let else_bb = f.addBasicBlock(name="else_bb")
  let join_bb = f.addBasicBlock(name="join_bb")
  builder.setInsertPoint(entry)
  let p0 = f.getArg(0).unwrap()
  let p1 = f.getArg(1).unwrap()
  let p2 = f.getArg(2).unwrap()
  let p3 = f.getArg(3).unwrap()
  let p4 = f.getArg(4).unwrap()
  let p5 = f.getArg(5).unwrap()
  let p6 = f.getArg(6).unwrap()
  let p7 = f.getArg(7).unwrap()
  let _ = p5
  let _ = p7
  let slot = builder.createAlloca(i32_t, name="slot")
  let _ = builder.createStore(p0, slot)
  let v = builder.createLoad(i32_t, slot, name="v")
  let cond = builder.createICmpSGT(v, p1, name="cond")
  let _ = builder.createCondBr(cond, then_bb, else_bb)

  builder.setInsertPoint(then_bb)
  let q = builder.createMul(p2, p3, name="q")
  let _ = builder.createStore(q, slot)
  let _ = builder.createBr(join_bb)

  builder.setInsertPoint(else_bb)
  let r = builder.createSRem(p2, p3, name="r")
  let _ = builder.createStore(r, slot)
  let _ = builder.createBr(join_bb)

  builder.setInsertPoint(join_bb)
  let w = builder.createLoad(i32_t, slot, name="w")
  let d = builder.createSDiv(p4, p6, name="d")
  let c = builder.createCall(add_f, [w, d], name="c")
  let _ = builder.createRet(c)

  let asm_mod = compile(mod) catch { _ => panic() }
  println(asm_mod)
}

///|
/// Regression test for the `dst == rhs` clobber in two-operand
/// integer ops. For a recursive fib-shaped function the
/// allocator puts the second call's return value in the first
/// argument register (rdi) and the final `add r1, r2` is
/// emitted with `dst == rhs == rdi`; copying the left operand
/// into `dst` first used to destroy the right operand, so
/// `fib(n)` computed `2 * fib(n-1)` instead of
/// `fib(n-1) + fib(n-2)`. The generated code must park the
/// right operand in the reserved r11 scratch before the copy.
test "x86_64 fib add with dst == rhs parks rhs in r11" {
  let ctx = @IR.Context::new()
  let mod = ctx.addModule("fib_dbg")
  let builder = ctx.createBuilder()
  let i32_t = ctx.getInt32Ty()
  let fty = ctx.getFunctionType(i32_t, [i32_t])
  let f = mod.addFunction(fty, "fib")
  let entry = f.addBasicBlock(name="entry")
  let then_bb = f.addBasicBlock(name="then_bb")
  let else_bb = f.addBasicBlock(name="else_bb")
  builder.setInsertPoint(entry)
  let n = f.getArg(0).unwrap()
  let one = ctx.getConstInt32(1)
  let cond = builder.createICmpSLE(n, one, name="cond")
  let _ = builder.createCondBr(cond, then_bb, else_bb)
  builder.setInsertPoint(then_bb)
  let _ = builder.createRet(n)
  builder.setInsertPoint(else_bb)
  let nm1 = builder.createSub(n, one, name="nm1")
  let r1 = builder.createCall(f, [nm1], name="r1")
  let two = ctx.getConstInt32(2)
  let nm2 = builder.createSub(n, two, name="nm2")
  let r2 = builder.createCall(f, [nm2], name="r2")
  let s = builder.createAdd(r1, r2, name="sum")
  let _ = builder.createRet(s)

  let asm_mod = compile(mod) catch { _ => panic() }
  let text = asm_mod.to_string()
  // The second call's return lands in %rdi; the add must save
  // it to %r11d before overwriting %edi with the first result.
  assert_true(text.contains("movl %edi, %r11d"))
  assert_true(text.contains("addl %r11d, %edi"))
}
