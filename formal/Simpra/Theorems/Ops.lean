import Simpra.Theorems.Basic
/-!
Soundness of the evaluator's primitive operations (`binOp`, `compareVals`, `chainCmp`, `unOp`,
`toBool`, `indexRead`, `callFn`): for operands whose run-time types are accepted by the static
typing tables of `typecheck`, the operation never raises a compile-time error, and its result
has the static result type.
-/
namespace Simpra

theorem newList_ok {c lt st u xs} (h : Inv c lt st) (hx : ∀ x ∈ xs, VT c.kind lt u x) :
    Sound (EP c lt st (.list u)) (newList xs st) :=
  ⟨_, LtExt.set h u, h.allocScript u xs hx, by simp [VT, LT.set], by simp, by simp⟩

theorem newList_strs {c lt st} (h : Inv c lt st) (l : List String) :
    Sound (EP c lt st (.list .str)) (newList (l.map fun p => Value.str (some p)) st) :=
  newList_ok h (by intro x hx; simp only [List.mem_map] at hx; obtain ⟨_, _, rfl⟩ := hx; trivial)

theorem elems_vt {c lt st u rf} (h : Inv c lt st) (hv : VT c.kind lt (.list u) (.list rf)) :
    ∀ x ∈ st.elems rf, VT c.kind lt u x := by
  rcases rf with _ | r
  · simp [State.elems]
  · simp [VT] at hv; exact (h.ltl r u hv).2.2

theorem allSame_of_vt {kind lt u v} {xs : List Value} (hv : VT kind lt u v)
    (hx : ∀ x ∈ xs, VT kind lt u x) : allSame v xs = true := by
  simp only [allSame, List.all_eq_true]
  intro x hxm; exact VT.sameCtor (hx x hxm) hv

theorem mem_foldl_distinct {x : Value} (l : List Value) : ∀ acc : List Value,
    x ∈ l.foldl (fun acc x => if containsEq acc x then acc else acc ++ [x]) acc → x ∈ acc ∨ x ∈ l := by
  induction l with
  | nil => intro acc h; exact Or.inl h
  | cons y ys ih =>
    intro acc h
    simp only [List.foldl] at h
    rcases ih _ h with h' | h'
    · split at h'
      · exact Or.inl h'
      · simp at h'; rcases h' with h' | h'
        · exact Or.inl h'
        · subst h'; simp
    · simp [h']

theorem mem_distinctBy {x : Value} {l : List Value} (h : x ∈ distinctBy l) : x ∈ l := by
  unfold distinctBy at h
  simpa using mem_foldl_distinct l [] h

theorem mem_listExcept {x : Value} {a b : List Value} (h : x ∈ listExcept a b) : x ∈ a :=
  (List.mem_filter.mp (mem_distinctBy h)).1

theorem mem_listIntersect {x : Value} {a b : List Value} (h : x ∈ listIntersect a b) : x ∈ a :=
  (List.mem_filter.mp (mem_distinctBy h)).1

@[simp] theorem Except.map_error' {α β} (f : α → β) (e : Err) :
    (f <$> (Except.error e : Except Err α)) = Except.error e := rfl

@[simp] theorem Except.map_ok' {α β} (f : α → β) (a : α) :
    (f <$> (Except.ok a : Except Err α)) = Except.ok (f a) := rfl

@[simp] theorem throw_eq {α} (e : Err) : (throw e : Except Err α) = Except.error e := rfl

@[simp] theorem BinOp.beq_self (o : BinOp) : (o == o) = true := by cases o <;> rfl

theorem checkedNum_eq (q : Dec) : checkedNum q =
    if q.num.natAbs ≤ Dec.maxAbs * q.den then .ok (.num (some q)) else .error .overflow := by
  unfold checkedNum Dec.checked; split <;> rfl

theorem toInt32_eq (d : Dec) : toInt32 d =
    if -2147483648 ≤ d.num.tdiv (d.den : Int) ∧ d.num.tdiv (d.den : Int) ≤ 2147483647 then
      .ok (d.num.tdiv (d.den : Int)) else .error .overflow := by
  unfold toInt32; split <;> simp_all

theorem checkTicks_eq (t : Int) : checkTicks t =
    if 0 ≤ t ∧ t ≤ maxTicks then .ok t else .error .overflow := by
  unfold checkTicks; split <;> simp_all

theorem checkSize_eq (n : Nat) : checkSize n =
    if n ≤ maxValueSize then .ok () else .error (.script "value size limit (SimpraCompilerOptions.MaxValueSize)") := rfl

theorem Sound.ofRet {c lt st t v} (h : Inv c lt st) (hv : VT c.kind lt t v) :
    Sound (EP c lt st t) (Simpra.ret v st) := EP.here h hv

theorem Sound.split {α} {P : α → Prop} {p : Prop} [Decidable p] {x y : Except Err α}
    (h1 : p → Sound P x) (h2 : ¬ p → Sound P y) : Sound P (if p then x else y) := by
  split
  · exact h1 (by assumption)
  · exact h2 (by assumption)

theorem Sound.ok_bind {α β} {P : β → Prop} {a : α} {f : α → Except Err β} (h : Sound P (f a)) :
    Sound P (Except.ok a >>= f) := h

@[simp] theorem Except.error_bind' {α β} (e : Err) (f : α → Except Err β) :
    (Except.error e >>= f) = Except.error e := rfl

@[simp] theorem Except.ok_bind' {α β} (a : α) (f : α → Except Err β) :
    (Except.ok a >>= f : Except Err β) = f a := rfl

theorem Sound.error_bind {α β} {P : β → Prop} {e : Err} {f : α → Except Err β} (h : e.runtime) :
    Sound P (Except.error e >>= f) := h

theorem Sound.split_bind {α β} {P : β → Prop} {p : Prop} [Decidable p] {x y : Except Err α}
    {f : α → Except Err β} (h1 : p → Sound P (x >>= f)) (h2 : ¬ p → Sound P (y >>= f)) :
    Sound P ((if p then x else y) >>= f) := by
  split
  · exact h1 (by assumption)
  · exact h2 (by assumption)

macro "elems_tac" : tactic => `(tactic| (
  intro x hx
  first
  | exact elems_vt (by assumption) (by assumption) x hx
  | (rcases List.mem_append.mp hx with hx | hx <;>
      first | exact elems_vt (by assumption) (by assumption) x hx | (simp at hx; subst hx; assumption))
  | exact elems_vt (by assumption) (by assumption) x (mem_listExcept hx)
  | exact elems_vt (by assumption) (by assumption) x (mem_listIntersect hx)
  | (simp only [List.mem_map] at hx; obtain ⟨_, _, rfl⟩ := hx; trivial)))

macro "sound_step" : tactic => `(tactic| first
  | ((with_reducible apply Sound.ofRet (by assumption)); first | trivial | (simp [VT]; done))
  | ((with_reducible apply Sound.ok); exact EP.here (by assumption) (by simp [VT]))
  | ((with_reducible apply Sound.err); simp [Err.runtime, KnownUnlisted]; done)
  | ((with_reducible apply Sound.split) <;> intro)
  | ((with_reducible apply Sound.split_bind) <;> intro)
  | ((with_reducible apply Sound.ok_bind); try dsimp only)
  | (simp only [Except.error_bind', Except.ok_bind']; done)
  | (simp only [throw_eq])
  | (simp only [Except.error_bind']; (with_reducible apply Sound.err); simp [Err.runtime, KnownUnlisted]; done)
  | (simp only [Except.ok_bind'])
  | exact newList_strs (by assumption) _
  | ((with_reducible apply newList_ok (by assumption)); elems_tac)
  | (exfalso; apply (by assumption : ¬ _); exact allSame_of_vt (by assumption) (elems_vt (by assumption) (by assumption)))
  | (split <;> intros))

theorem binOp_arith (c : Ctx) {lt st tl tr t lv rv} (h : Inv c lt st) (op : BinOp)
    (hop : op = .add ∨ op = .sub ∨ op = .mul ∨ op = .div ∨ op = .idiv)
    (hb : binTy op tl tr = .ok t) (hl : VT c.kind lt tl lv) (hr : VT c.kind lt tr rv) :
    Sound (EP c lt st t) (binOp c.h op lv rv st) := by
  rcases hop with rfl | rfl | rfl | rfl | rfl
  all_goals rcases tl with _ | _ | _ | _ | _ | (_ | _ | _ | _ | _ | a | a | a) | a | a
  all_goals rcases tr with _ | _ | _ | _ | _ | (_ | _ | _ | _ | _ | b | b | b) | b | b
  all_goals simp [binTy, arithSig, notFound, Ty.isScalar] at hb
  all_goals (try (split at hb <;> simp at hb))
  all_goals (try (rename_i heq; split at heq <;> simp at heq))
  all_goals (try (obtain ⟨rfl, rfl⟩ := ‹(_ : Ty) = _ ∧ (_ : Bool) = _›))
  all_goals subst_vars
  all_goals rcases lv with (_ | x) | (_ | x) | (_ | x) | (_ | x) | ra | oa <;> (try (revert hl; simp [VT]; done))
  all_goals rcases rv with (_ | y) | (_ | y) | (_ | y) | (_ | y) | rb | ob <;> (try (revert hr; simp [VT]; done))
  all_goals simp [binOp, Value.unify, Value.isUntyped, Value.isScalar, retBool, checkedNum_eq, checkTicks_eq, toInt32_eq, appendScalar, throw_eq, checkSize_eq]
  all_goals repeat' sound_step



/-- The value-level pipeline shared by the binary-operator lemmas: split the static types two
levels deep, discard the combinations the typing table rejects, split the values, evaluate. -/
theorem binOp_is (c : Ctx) {lt st tl tr t lv rv} (h : Inv c lt st) (op : BinOp)
    (hop : op = .is ∨ op = .isNot ∨ op = .in_ ∨ op = .notIn ∨ op = .anyIn ∨ op = .allIn ∨
      op = .anyNotIn ∨ op = .allNotIn ∨ op = .like ∨ op = .min ∨ op = .max)
    (hb : binTy op tl tr = .ok t) (hl : VT c.kind lt tl lv) (hr : VT c.kind lt tr rv) :
    Sound (EP c lt st t) (binOp c.h op lv rv st) := by
  rcases hop with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl
  all_goals cases tl <;> cases tr <;> simp [binTy, eqSig, inSig, anyAllSig, minMaxSig, notFound] at hb
  all_goals (try (split at hb <;> simp at hb))
  all_goals (try (rename_i a; cases a <;> simp at hb))
  all_goals subst_vars
  all_goals rcases lv with (_ | x) | (_ | x) | (_ | x) | (_ | x) | ra | oa <;> (try (revert hl; simp [VT]; done))
  all_goals rcases rv with (_ | y) | (_ | y) | (_ | y) | (_ | y) | rb | ob <;> (try (revert hr; simp [VT]; done))
  all_goals simp [binOp, Value.unify, Value.isUntyped, Value.isScalar, inList, anyAll, isEq, retBool]
  all_goals repeat' sound_step

theorem binOp_matches (c : Ctx) (hc : CtxOk c) {lt st tl tr t lv rv} (h : Inv c lt st)
    (hb : binTy .matches tl tr = .ok t) (hl : VT c.kind lt tl lv) (hr : VT c.kind lt tr rv) :
    Sound (EP c lt st t) (binOp c.h .matches lv rv st) := by
  cases tl <;> cases tr <;> simp [binTy, notFound] at hb
  subst hb
  rcases lv with (_ | x) | (_ | x) | (_ | x) | (_ | x) | ra | oa <;> (try (revert hl; simp [VT]; done))
  all_goals rcases rv with (_ | y) | (_ | y) | (_ | y) | (_ | y) | rb | ob <;> (try (revert hr; simp [VT]; done))
  all_goals simp [binOp, Value.unify, Value.isUntyped, Value.isScalar, retBool]
  all_goals try (exact EP.here h trivial)
  cases hrx : c.h.regex x y (!st.opts.caseSensitive) with
  | ok b => exact EP.here (h.emit _) trivial
  | error e =>
    rcases hc.host.2.2.2 _ _ _ _ hrx with rfl | ⟨m, rfl⟩
    · exact trivial
    · simp [Sound, Err.runtime]

theorem binOp_ok (c : Ctx) (hc : CtxOk c) {lt st op tl tr t lv rv} (h : Inv c lt st)
    (hb : binTy op tl tr = .ok t) (hl : VT c.kind lt tl lv) (hr : VT c.kind lt tr rv) :
    Sound (EP c lt st t) (binOp c.h op lv rv st) := by
  cases op
  · exact binOp_arith c h _ (by simp) hb hl hr
  · exact binOp_arith c h _ (by simp) hb hl hr
  · exact binOp_arith c h _ (by simp) hb hl hr
  · exact binOp_arith c h _ (by simp) hb hl hr
  · exact binOp_arith c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_is c h _ (by simp) hb hl hr
  · exact binOp_matches c hc h hb hl hr

/-! ### Other primitives -/


theorem toInt32_sound {P : Int → Prop} (d : Dec) (hp : ∀ x, P x) : Sound P (toInt32 d) := by
  rw [toInt32_eq]; split
  · exact hp _
  · exact trivial

theorem substring_sound (s : String) (i n : Dec) : Sound (fun _ => True) (substringImpl s i n) := by
  unfold substringImpl
  refine Sound.bind (toInt32_sound (P := fun _ => True) i (fun _ => trivial)) fun a _ => ?_
  refine Sound.bind (toInt32_sound (P := fun _ => True) n (fun _ => trivial)) fun b _ => ?_
  simp only []
  repeat' (first | (apply Sound.split <;> intro) | (exact trivial) | (simp only [throw_eq]; exact (by simp [KnownUnlisted] : "ArgumentOutOfRangeException" ∈ KnownUnlisted)) | split)


theorem toBool_sound {kind lt t v} (hb : toBoolOk t = true) (hv : VT kind lt t v) :
    Sound (fun _ => True) (toBool v) := by
  cases t <;> simp [toBoolOk] at hb <;>
    rcases v with _ | _ | _ | _ | _ | _ <;> simp_all [VT, toBool] <;> trivial

theorem unOp_sound {kind lt op t0 t v} (hu : unaryTy op t0 = .ok t) (hv : VT kind lt t0 v) :
    Sound (VT kind lt t) (unOp op v) := by
  cases op <;> cases t0 <;> simp [unaryTy, ioe] at hu <;> subst hu <;>
    rcases v with _ | _ | _ | _ | _ | _ <;> simp_all [VT, unOp, Value.isUntyped, checkedNum_eq] <;>
    first | trivial | (split <;> trivial)

theorem compareVals_sound {kind lt op tl tr t lv rv} (hc : cmpTy tl tr = .ok t)
    (hl : VT kind lt tl lv) (hr : VT kind lt tr rv) : Sound (fun _ => True) (compareVals op lv rv) := by
  unfold cmpTy at hc
  split at hc
  · rename_i hs
    cases tl <;> cases tr <;> simp [cmpSig] at hs <;>
      rcases lv with _ | _ | _ | _ | _ | _ <;> (try (revert hl; simp [VT]; done)) <;>
      rcases rv with _ | _ | _ | _ | _ | _ <;> (try (revert hr; simp [VT]; done)) <;>
      simp [compareVals, Value.unify, Value.isUntyped, Value.isScalar] <;> trivial
  · split at hc <;> simp [argEx, notFound] at hc

theorem chainCmp_sound {kind lt op tl tr lv rv} (hc : chainSig tl tr = true)
    (hl : VT kind lt tl lv) (hr : VT kind lt tr rv) : Sound (fun _ => True) (chainCmp op lv rv) := by
  cases tl <;> cases tr <;> simp [chainSig] at hc <;>
    rcases lv with _ | _ | _ | _ | _ | _ <;> (try (revert hl; simp [VT]; done)) <;>
    rcases rv with _ | _ | _ | _ | _ | _ <;> (try (revert hr; simp [VT]; done)) <;>
    simp [chainCmp, compareVals, Value.unify, Value.isUntyped, Value.isScalar] <;> trivial


@[simp] theorem Dec.zero_num : (0 : Dec).num = 0 := rfl
@[simp] theorem Dec.zero_den : (0 : Dec).den = 1 := rfl

theorem truncNat_lt (i : Dec) (n : Nat) (h1 : (Dec.cmp i 0 != .lt) = true)
    (h2 : (Dec.cmp i (Dec.ofNat n) == .lt) = true) : i.truncNat < n := by
  unfold Dec.cmp at h1 h2
  simp [Dec.ofNat, compare, compareOfLessAndEq] at h1 h2
  have hnn : 0 ≤ i.num := h1.1
  have hlt : i.num < n * i.den := by
    apply Int.not_le.mp
    intro hle
    have := h2 hle
    split at this <;> simp at this
  have hden : (0 : Int) < i.den := by
    rcases Nat.eq_zero_or_pos i.den with h0 | h0
    · rw [h0] at hlt; simp at hlt; omega
    · exact_mod_cast h0
  unfold Dec.truncNat
  rw [Int.tdiv_eq_ediv_of_nonneg hnn]
  have h3 := (Int.ediv_lt_iff_lt_mul hden).mpr hlt
  have h4 : (0:Int) ≤ i.num / i.den := Int.ediv_nonneg hnn (Int.le_of_lt hden)
  omega

theorem getD_mem {xs : List Value} {k : Nat} (hk : k < xs.length) (d : Value) : xs.getD k d ∈ xs := by
  simp [List.getD, List.getElem?_eq_getElem hk]

/-- `miss` is the value of a read with no underlying value (`staticNullRead`): any value of the
result type, and exactly the element type's missing value for a list. -/
theorem indexRead_sound {c lt st t ti te v iv miss} (h : Inv c lt st) (hi : indexTy t ti = .ok te)
    (hv : VT c.kind lt t v) (hiv : VT c.kind lt ti iv) (hmiss : VT c.kind lt te miss)
    (hlist : ∀ u, t = .list u → miss = te.missing) :
    Sound (EP c lt st te) (indexRead v iv miss st) := by
  cases t <;> simp [indexTy, notFound, ioe] at hi
  · -- list
    rename_i u
    split at hi <;> simp at hi
    subst_vars
    rw [hlist _ rfl]
    rcases v with _ | _ | _ | _ | rf | _ <;> (try (revert hv; simp [VT]; done))
    rcases iv with _ | _ | _ | _ | _ | _ <;> (try (revert hiv; simp [VT]; done))
    rename_i ix
    simp only [indexRead]
    refine Sound.bind (Sound.checked (P := fun _ => True) _ (fun _ => trivial)) fun i _ => ?_
    have hel := elems_vt h hv
    apply Sound.split
    · intro hc
      simp only [Bool.and_eq_true] at hc
      exact Sound.ofRet h (hel _ (getD_mem (truncNat_lt i _ hc.1 hc.2) _))
    · intro _
      apply Sound.split
      · intro _; exact Sound.ofRet h (VT.missing _ _ _)
      · intro hu
        simp at hu
        apply Sound.ofRet h
        split
        · rename_i x xs' heq
          have hx := hel x (by rw [heq]; simp)
          cases u <;> simp [Ty.missing, Value.isUntyped] at hu <;>
            rcases x with _ | _ | _ | _ | _ | _ <;> simp_all [VT, Value.missingLike]
        · cases u <;> simp [Ty.missing, Value.isUntyped] at hu <;> simp [VT]
  · -- dict
    rename_i u vt
    split at hi <;> simp at hi
    subst_vars
    rcases v with _ | _ | _ | _ | _ | (_ | o) <;> (try (revert hv; simp [VT]; done))
    · simp only [indexRead]; exact Sound.ofRet h hmiss
    · rcases iv with _ | (_ | k) | _ | _ | _ | _ <;> (try (revert hiv; simp [VT]; done))
      · simp only [indexRead]; exact Sound.ofRet h hmiss
      · simp only [indexRead]
        simp only [VT] at hv
        split
        · rename_i x hx
          exact Sound.ofRet (h.emit _) (h.dict o u vt hv.1 hv.2 k x hx)
        · exact Sound.ofRet h hmiss



theorem CV_of_host {c lt st f ts t vs v} (hc : CtxOk c) (h : Inv c lt st)
    (hs : c.h.fnSig f ts = some t) (hf : c.h.fn f vs = .ok v) : CV c.kind lt st.heap t v := by
  have ha := hc.host.1 f ts t vs v hs hf
  have hr := hc.host.2.1 f vs v hf
  have hok := hc.sig f ts t hs
  by_cases hv : ∃ r, v = .list (some r)
  · obtain ⟨r, rfl⟩ := hv
    cases t <;> simp [Ty.admits] at ha
    rename_i u
    simp only [CV]
    intro x hx
    simp [Value.refBelow] at hr
    rw [h.frozen r hr] at hx
    have hu := Ty.propOk_list hok
    have hax := ha x hx
    exact VT.of_admits hu.1 (Ty.admits_not_list hu.2 hax) hax
  · simp only [not_exists] at hv
    exact CV.of_vt (VT.of_admits hok hv ha) hv

theorem callFn_host {c lt st f ts t vs} (hc : CtxOk c) (h : Inv c lt st)
    (hs : c.h.fnSig f ts = some t) : Sound (EP c lt st t) (callFn c.h f vs (some false) st) := by
  simp only [callFn]
  simp
  cases hf : c.h.fn f vs with
  | error e =>
    obtain ⟨n, rfl⟩ := hc.host.2.2.1 f vs e hf
    exact trivial
  | ok v =>
    exact (copyList_ok (h.emit _) (CV_of_host (st := st) hc h hs hf)).weaken (LtExt.refl lt) rfl rfl


theorem sum_sound (xs : List Value) (acc : Dec) :
    Sound (fun _ => True) (xs.foldlM (fun (acc : Dec) x => match x with
      | .num n => (acc.add (numD n)).checked
      | _ => pure acc) acc) := by
  induction xs generalizing acc with
  | nil => exact trivial
  | cons x xs ih =>
    rw [List.foldlM_cons]
    refine Sound.bind (Q := fun _ => True) ?_ (fun a _ => ih a)
    split
    · exact Sound.checked _ (fun _ => trivial)
    · exact trivial

theorem sum_all {c lt st r} (h : Inv c lt st) (hv : VT c.kind lt (.list .num) (.list (some r))) :
    ∀ x ∈ st.heap.lists r, x.sameCtor (.num none) = true := by
  intro x hx
  simp only [VT] at hv
  have := (h.ltl r _ hv).2.2 x hx
  rcases x with _ | _ | _ | _ | _ | _ <;> simp_all [VT, Value.sameCtor]

theorem callFn_builtin {c lt st f ts t vs} (h : Inv c lt st) (hb : builtinSig f ts = some t)
    (hv : VTs c.kind lt ts vs) : Sound (EP c lt st t) (callFn c.h f vs (some true) st) := by
  unfold builtinSig at hb
  split at hb <;> simp at hb <;> subst hb
  all_goals rcases vs with _ | ⟨v1, _ | ⟨v2, _ | ⟨v3, _ | ⟨v4, vs⟩⟩⟩⟩ <;> simp [VTs] at hv
  all_goals (try obtain ⟨hv, hv2, hv3⟩ := hv)
  all_goals (try obtain ⟨hv, hv2⟩ := hv)
  all_goals rcases v1 with (_ | a) | (_ | a) | (_ | a) | (_ | a) | ra | oa <;> (try (revert hv; simp [VT]; done))
  all_goals (try (rcases v2 with (_ | b) | (_ | b) | (_ | b) | (_ | b) | rb | ob <;> (try (revert hv2; simp [VT]; done))))
  all_goals (try (rcases v3 with (_ | d) | (_ | d) | (_ | d) | (_ | d) | rd | od <;> (try (revert hv3; simp [VT]; done))))
  all_goals (try (rcases ra with _ | ra))
  all_goals simp [callFn, checkedNum_eq, toInt32_eq, throw_eq]
  all_goals repeat' (first | sound_step | (exfalso; apply (by assumption : ¬ _); exact sum_all (by assumption) (by assumption)) | (refine Sound.bind (substring_sound _ _ _) fun _ _ => ?_) | (refine Sound.bind (sum_sound _ _) fun _ _ => ?_))

end Simpra
