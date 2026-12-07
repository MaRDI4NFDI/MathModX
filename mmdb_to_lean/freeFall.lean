import Mathlib

namespace MathModDB

/-- Free fall height equation (MaRDI Q6674365): `d/dt x = v`.
`x` = free fall height (Q6673991), `v` = free fall velocity (Q6673994),
`t` = time (Q6534304). -/
def FreeFallHeightEquation (x v : ℝ → ℝ) : Prop :=
  ∀ t : ℝ, HasDerivAt x (v t) t

/-- The vacuum solutions satisfy the free fall height equation:
height x₀ + v₀ t − ½ g t² (Q6775754), velocity v₀ − g t (Q7401965). -/
theorem freeFallHeightEquation_vacuum (x₀ v₀ g : ℝ) :
    FreeFallHeightEquation
      (fun t => x₀ + v₀ * t - g / 2 * t ^ 2)
      (fun t => v₀ - g * t) := by
  intro t
  have h := (((hasDerivAt_id' t).const_mul v₀).const_add x₀).sub
    ((hasDerivAt_pow 2 t).const_mul (g / 2))
  convert h using 1 <;> norm_num <;> ring

end MathModDB
