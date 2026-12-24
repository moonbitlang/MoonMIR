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
