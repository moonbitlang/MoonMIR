///|
pub struct X86Module {
  insts : Array[X86Asm]
}

///|
pub impl Show for X86Module with fn output(self, logger) {
  self.insts.map(inst => "\{inst}\n").join("")
  |> str => { &Logger::write_string(logger, str) }
}

///|
/// Compile a MoonLLVM module to x86-64 assembly (System V AMD64
/// ABI). This reuses the architecture-generic pipeline
/// (translate -> legalize -> register allocation -> post-RA);
/// only the final MIR-to-assembly conversion is x86-64 specific.
pub fn compile(mod : @IR.Module) -> X86Module raise {
  let mir_mod = @MoonMIR.Module::new(@MoonMIR.ArchConfig::x86_64())
  mir_mod.translate_llvm_module(mod)
  mir_mod.legalize()
  mir_mod.alloc_register()
  mir_mod.post_ra()
  let insts = mir_module_to_x86(mir_mod)
  X86Module::{ insts, }
}
