namespace Firth.Agent

/-- The names of the primitives the agent language accepts beyond the
kernel's `surfacePrimitives`: `send`, which threads the linear `World`.

A plain list, in a module that imports nothing, so that what reads only the
names does not rest on the elaborator. The compiler's `targetPrimitive`
refuses these names, and the target statements of proof records rest on it:
were the names derived from `worldPrimitiveSchemes`, every change to the
elaborator's types would change those statements' digests with nothing in
the theorems changed. `worldPrimitiveSchemes` gives each name its typing
scheme, and `worldPrimitiveSchemes_names` keeps the two lists the same. -/
def worldPrimitives : List String := ["send"]

end Firth.Agent
