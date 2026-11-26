import Simpra.Theorems.BlockSound
/-!
# G10: type soundness of `run`

After a successful `typecheck`, on a heap that conforms to the schema and a host that conforms
to its signatures, evaluation never raises a compile-time error (`Err.compile`/`Err.reject`):
every error it raises is a run-time error in the whitelist (`Err.runtime`).
-/
namespace Simpra

/-- `Heap.conforms` with the object kinds made explicit (they are needed to state
`Host.fnConforms`). -/
def Heap.conformsVia (S : Schema) (hp : Heap) (kind : ObjId → Option Ty) : Prop :=
  S.wf ∧ hp.fresh ∧ kind 0 = some (.obj S.root) ∧
    ∀ o, match kind o with
      | some (.obj c) =>
        ∀ p, match S.props c p with
          | some t => ∃ v, hp.objs o p = some v ∧ t.admits kind hp.lists v
          | none => hp.objs o p = none
      | some (.dict t _) => ∀ k v, hp.objs o k = some v → t.admits kind hp.lists v
      | _ => True

theorem Heap.conforms_iff (S : Schema) (hp : Heap) :
    hp.conforms S ↔ ∃ kind, hp.conformsVia S kind := by
  constructor
  · rintro ⟨hwf, hfr, kind, h0, hk⟩
    exact ⟨kind, hwf, hfr, h0, hk⟩
  · rintro ⟨kind, hwf, hfr, h0, hk⟩
    exact ⟨hwf, hfr, kind, h0, hk⟩

theorem Sound.errors {α} {P : α → Prop} {m : Except Err α} (h : Sound P m) :
    ∀ e, m = .error e → e.runtime := by
  intro e he; subst he; exact h

theorem lookup_map_missing (vars : List (String × Ty)) (x : String) (t : Ty)
    (h : vars.lookup x = some t) :
    (vars.map (fun (p : String × Ty) => (p.1, p.2.missing))).lookup x = some t.missing := by
  induction vars with
  | nil => simp [List.lookup] at h
  | cons a vs ih =>
    obtain ⟨y, u⟩ := a
    by_cases hxy : x = y
    · subst hxy; simp [List.lookup] at h ⊢; exact h ▸ rfl
    · have hb : (x == y) = false := by simp [hxy]
      simp only [List.map, List.lookup, hb] at h ⊢
      exact ih h

/-- The initial state of `run` satisfies the invariant. -/
theorem Inv.init {h : Host} {S : Schema} {heap : Heap} {kind : ObjId → Option Ty}
    {vars : List (String × Ty)} (hconf : heap.conformsVia S kind) (opts : ActiveOpts) :
    Inv ⟨h, S, vars, kind, heap.lists, heap.next⟩ (fun _ => none)
      { env := vars.map (fun (x, t) => (x, t.missing)), heap, opts, trace := [], schema := S,
        tys := vars } := by
  obtain ⟨hwf, hfr, h0, hk⟩ := hconf
  constructor
  · rfl
  · rfl
  · intro o cl p t hko hp
    dsimp only at hko hp ⊢
    have := hk o
    rw [hko] at this
    have := this p
    rw [hp] at this
    obtain ⟨v, hv, ha⟩ := this
    refine ⟨v, hv, ?_⟩
    have hok := hwf cl p t hp
    by_cases hl : ∃ r, v = .list (some r)
    · obtain ⟨r, rfl⟩ := hl
      cases t <;> simp [Ty.admits] at ha
      rename_i u
      have hu := Ty.propOk_list hok
      refine ⟨hfr.1 o p _ hv, rfl, ?_⟩
      intro x hx
      exact VT.of_admits hu.1 (Ty.admits_not_list hu.2 (ha x hx)) (ha x hx)
    · simp only [not_exists] at hl
      have hvt : VT kind (fun _ => none) t v := VT.of_admits hok hl ha
      cases t <;> rcases v with _ | _ | _ | _ | (_ | r) | _ <;> simp_all [PV]
  · intro o cl p hko hp
    dsimp only at hko hp ⊢
    have := hk o
    rw [hko] at this
    have := this p
    rw [hp] at this
    exact this
  · intro o t vt hko hok k v hv
    dsimp only at hko hv ⊢
    have := hk o
    rw [hko] at this
    have ha := this k v hv
    have ht := Ty.propOk_dict hok
    exact VT.of_admits ht.1 (Ty.admits_not_list ht.2 ha) ha
  · intro r u hr; cases hr
  · exact Nat.le_refl _
  · intro r _; rfl
  · intro x t hx
    exact ⟨t.missing, lookup_map_missing vars x t hx, VT.missing _ _ t⟩
  · intro r hr; cases hr

/-- **G10 (type soundness).** If `typecheck` accepts the program, the heap conforms to the
schema (through the object kinds `kind`), the host conforms to its signatures relative to the
same kinds and the initial heap, and the host's signatures are well formed, then every error
`run` returns is a run-time error from the whitelist (`Err.runtime`). In particular evaluation
never hits a type error: no `Err.compile`, no `Err.reject`. -/
theorem run_errors_runtime (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (kind : ObjId → Option Ty) (hheap : heap.conformsVia S kind)
    (hhost : h.fnConforms kind heap.lists heap.next) (hsig : h.sigWf)
    (vars : List (String × Ty)) (htc : typecheck h S o p = .ok vars) :
    ∀ e, run h S o heap p = .error e → e.runtime := by
  let c : Ctx := ⟨h, S, vars, kind, heap.lists, heap.next⟩
  have hc : CtxOk c := ⟨hheap.1, hheap.2.2.1, hhost, hsig⟩
  have hinv := Inv.init (h := h) (vars := vars) hheap (ActiveOpts.ofOpts o)
  unfold run
  rw [htc]
  simp only [Except.ok_bind']
  cases p with
  | block ss =>
    simp only [typecheck] at htc
    obtain ⟨⟨b, ts⟩, hb, htc⟩ := bind_ok htc
    cases htc
    have ha : Agree ⟨(ActiveOpts.ofOpts o).isMutable, (ActiveOpts.ofOpts o).canEnableMutable, []⟩
        { env := ts.vars.map (fun (x, t) => (x, t.missing)), heap, opts := ActiveOpts.ofOpts o,
          trace := [], schema := S, tys := ts.vars } := ⟨rfl, rfl⟩
    exact (execBlock_sound c hc ss _ _ _ b ts hinv ha hb (VSub.refl _)).errors
  | expr e =>
    simp only [typecheck] at htc
    obtain ⟨t, ht, htc⟩ := bind_ok htc
    cases htc
    simp only []
    apply Sound.errors (P := fun _ => True)
    refine Sound.bind (evalExpr_sound c hc e _ _ t hinv ht) ?_
    intro _ _
    exact Sound.ok trivial

/-- **G10**, as ruled: after a successful `typecheck`, on a conforming heap and host, `run`
never returns a compile-time error. -/
theorem G10_typeSound (h : Host) (S : Schema) (o : Opts) (heap : Heap) (p : Program)
    (kind : ObjId → Option Ty) (hheap : heap.conformsVia S kind)
    (hhost : h.fnConforms kind heap.lists heap.next) (hsig : h.sigWf)
    (vars : List (String × Ty)) (htc : typecheck h S o p = .ok vars) :
    (∀ m, run h S o heap p ≠ .error (.compile m)) ∧ (∀ x, run h S o heap p ≠ .error (.reject x)) := by
  have := run_errors_runtime h S o heap p kind hheap hhost hsig vars htc
  exact ⟨fun m hm => this _ hm, fun x hx => this _ hx⟩

end Simpra
