import Cyber

/-! Deterministic, unsigned decimal words for the isolated Foundry comparison.
    The first word of each line selects a test. Inputs and expected outcomes
    come from Lean. The bridge only packs words for abi.decode. -/
open Cyber

def emitRow (group : String) (xs : List Nat) : IO Unit :=
  IO.println (group ++ " " ++ String.intercalate " " (xs.map toString))

def payments : IO Unit := do
  for rate in [0, 1, 50, 100, 333, 999, 1000, 10000, 10001, 65535] do
    let edge := (Fees.limit - 1) / max 1 rate
    let inputs := [0, 1, 9, 10, 99, 100, 101, 9999, 10000, 10001, 2^128-1, 2^128,
      edge-1, edge, edge+1, Fees.limit-1]
    for amount in inputs.eraseDups do
      if amount < Fees.limit then
        for platform in [0, 1, 2] do
          let t : Fees.Terms := ⟨amount, rate, 1000, 1, platform⟩
          let row := match Checked.run Checked.payment t with
            | none => [0, 0, 0]
            | some (net, fee) => [1, net, fee]
          emitRow "fee" ([amount, rate, platform] ++ row)

def indices : IO Unit := do
  let top := Index.limit - 1
  let one := Index.one
  let norms := [one, one+1, one+one/2-1, top-1, top]
  for amount in [0, 1, 2, 3, one-1, one, one+1, top-1, top] do
    for current in norms do
      for snap in norms do
        for d in [0, 1, 2, 63, 127, 254, 255, 256, 257, top] do
          let result := Word.balance amount current snap d
          emitRow "balance" [amount, current, snap, d, result.isSome.toNat, result.getD 0]
  for m in norms do
    for p in [1, 2, 3, 11, 1000, 2^128, one+1, top] do
      for r in [1, max 1 (p/3), max 1 (p/2), max 1 (p-1), p].eraseDups do
        for scale in [0, 255, top-1, top] do
          let result := Word.reduce m scale r p
          let (next, s) := result.getD (0,0)
          emitRow "reduce" [m, scale, r, p, result.isSome.toNat, next, s]

def roles : IO Unit := do
  let levels := [0, 1, 97, 98, 99, 100, 200, 201, Index.limit-1]
  for direct in levels do
    for needed in levels do
      for adapter in [Access.Adapter.absent, .failed] ++ levels.map Access.Adapter.returns do
        let (mode, answer) := match adapter with
          | .absent => (0,0)
          | .failed => (1,0)
          | .returns r => (2,r)
        emitRow "role" [direct, needed, mode, answer, (Access.authorize direct needed adapter).toNat,
          (Access.exactRole direct needed adapter).toNat]

def switches : IO Unit := do
  let mut admins : Switch.Admins := ⟨101,102⟩
  let mut g := Switch.clear
  let mut localGate := Switch.clear
  -- Raise, propose, confirm (0..2 global and 3..5 local), rotate (6).
  let steps : List (Nat × Nat × Nat) :=
    [(0,103,0),(2,101,0),(0,101,0),(0,102,0),(2,102,0),(1,101,0),(2,101,0),
     (3,102,0),(4,101,0),(5,101,0),(6,101,0),(6,101,102),(6,101,103),
     (2,102,0),(5,103,0),(1,103,0),(2,102,0),(5,101,0),(4,102,0),(5,103,0),
     (3,103,0),(4,103,0),(4,102,0),(5,103,0),(6,101,104),(6,103,101)]
  for _ in [:4] do
    for (op, who, replacement) in steps do
      let mut ok := false
      if op == 6 then
        let result := Switch.rotate admins who replacement
        ok := result.isSome
        admins := result.getD admins
      else
        let action : Switch.Action := match op % 3 with
          | 0 => .raise
          | 1 => .propose
          | _ => .confirm
        let result := Switch.run admins (if op < 3 then g else localGate) who action
        ok := result.isSome
        if op < 3 then g := result.getD g else localGate := result.getD localGate
      emitRow "switch" [op, who, replacement, ok.toNat, admins.left, admins.right, g.killed.toNat,
        g.proposer, localGate.killed.toNat, localGate.proposer, (Switch.permits g localGate).toNat]

namespace VaultTrace
open Cyber.Vault

-- Retain the slots of three certificate IDs. A reset removes all active
-- snapshots, represented here by three zero-unit rows in the new epoch.
def fresh : Pool := {empty with rows := List.replicate 3 ⟨0, Index.one, 0⟩}

def applyStep (p : Pool) (op id n : Nat) : Option Pool := do
  let e ← p.rows[id]?
  let write := fun add take =>
    checkpoint p (p.rows.take id) e (p.rows.drop (id+1)) add take
  if op == 0 then
    if n == 0 || p.assets + n ≥ Index.limit then none else some (write n 0)
  else if p.assets == 0 || n > p.assets then none
  else if n == p.assets then some fresh
  else
    let own := if op == 1 then min n (claim p.index p.scale e) else 0
    let q := if own == 0 then p else write 0 own
    if own == n then some q else some (loss q (p.assets - n))

def vault : IO Unit := do
  let mut p := fresh
  let top := Index.limit - 1
  -- Deposit, withdraw for one ID, or apply a shared withdrawal.
  let steps : List (Nat × Nat × Nat) :=
    [(0,0,1),(0,1,1),(2,0,1),(2,0,1),(2,0,0),(0,1,0),(0,0,top),(0,1,1),
     (2,0,top-1),(0,1,top-1),(2,0,top),(0,0,1000),(0,1,100),(1,1,750),
     (0,2,750),(1,0,1),(1,0,2000),(1,0,1099),(0,2,100)] ++
     (List.replicate 90 [(0,1,900),(2,0,900)]).flatten ++
     [(0,0,900),(1,0,900),(1,1,50),(2,0,51),(2,0,50),(0,1,15),(0,2,10),(1,2,3)]
  for (op,id,n) in steps do
    let result := applyStep p op id n
    p := result.getD p
    let claims := p.rows.map (claim p.index p.scale)
    emitRow "vault" ([op, id, n, result.isSome.toNat, p.assets, p.nominal, p.index, p.scale] ++ claims)

end VaultTrace

namespace Trades
open Cyber.Trade

-- 0 post, 1 fill N units, 2 void lot N, 3 settle lot N, 4 cancel.
-- Independent traces on both sides. A void can undo the first or last lot.
def replay : IO Unit := do
  let cases : List (List (Nat × Nat)) := [
    [(1,1),(1,1),(2,0),(1,2),(3,2),(3,1)],
    [(1,1),(1,1),(4,0),(2,1),(3,0)],
    [(1,1),(1,2),(4,0),(3,1),(2,0)],
    [(1,2),(2,0),(1,1),(1,1),(3,1),(2,2),(4,0)],
    [(1,3),(2,0),(4,0)]]
  for sell in [true,false] do
    let t : Terms := ⟨3, 5, sell⟩
    for steps in cases do
      let mut b := post t
      let mut lots : Array Fill := #[]
      for (op, n) in (0,0) :: steps do
        if op == 1 then
          b := accept t b n
          let some f := b.pending.head? | throw (IO.userError "no fill")
          lots := lots.push f
        else if op == 2 || op == 3 then
          let some f := lots[n]? | throw (IO.userError "invalid lot")
          unless b.pending.contains f do throw (IO.userError "concluded lot")
          let rest := b.pending.erase f
          b := if op == 2 then voidFill t b f rest else settle b f rest
        else if op == 4 then
          b := cancel t b
        emitRow "trade" [sell.toNat, op, n, b.accepted, b.paid, b.closed, b.distributed,
          b.reserved, b.cash, b.cancelled.toNat, b.pending.length]

-- Run the extracted pricing fragment on fresh offers, after a partial
-- void, and on two large sells where multiplication must fail.
def tryQuote (t : Terms) (history : Bool) (k m p : Nat) : IO Unit := do
  let fresh := post t
  let b := if history then
      let two := accept t (accept t fresh 1) 1
      voidFill t two ⟨1,1⟩ (two.pending.take 1)
    else fresh
  let result := evaluate t b k m p
  let reason := if result.isSome then 0
    else if k = 0 then 1
    else if k > t.units - b.accepted then 2
    else if t.price * (b.accepted + k) ≥ Index.limit then 3
    else if t.price > 0 && charge t b.accepted b.paid k == 0 then 4
    else 1
  emitRow "quote" [t.sell.toNat, t.price, history.toNat, k, m, p, b.accepted, b.paid,
    reason, result.getD 0]

def quotes : IO Unit := do
  for sell in [true,false] do
    for (price,history) in [(0,false),(1,false),(2,false),(5,false),(7,false),(5,true)] do
      for (m,p) in [(0,0),(1,1),(2,0),(0,2),(4,10)] do
        for k in [0,1,2,3,4] do
          tryQuote ⟨3,price,sell⟩ history k m p
  for k in [2,3] do tryQuote ⟨3,Index.limit - 1,true⟩ false k 0 0

end Trades

def allocations : IO Unit := do
  for price in [1, 3, 7, 10, 33, 1001] do
    for candidate in [100, 1000 * 10^6, 1001 * 10^6 + 1] do
      for escrow in [candidate, candidate + 1234] do
        let charged := Round.used candidate 6 (price * Round.wad)
        emitRow "round" [price * Round.wad, candidate, escrow, charged, escrow - charged,
          Round.units candidate 6 (price * Round.wad)]

namespace Paid
open Payment

-- Each byte identifies a successful action (1..11). Bit 4 indicates that
-- it occurred strictly after expiry. The earliest byte is least significant.
def commands : List Command :=
  [.sign,.pay,.atomic,.finish,.askA,.askB,.revoke,.directA,.directB,.sync,.expire]

abbrev Paths := Array (Agreement × List Nat)

def paths (expiry now : Nat) (seeds : Paths) : IO Paths := do
  let mut seen := seeds
  let mut i := 0
  while i < seen.size do
    let some (s, path) := seen[i]? | throw (IO.userError "missing agreement")
    for (cmd, k) in commands.zipIdx 1 do
      if let some t := Payment.run s expiry now cmd then
        unless seen.any (·.1 == t) do
          let op := if now > 100 then k + 16 else k
          seen := seen.push (t, path ++ [op])
    i := i + 1
  return seen

def cases : IO Unit := do
  let initial := #[(({} : Agreement), ([] : List Nat))]
  let terms : Fees.Terms := ⟨10000 * 10^6, 10, 10, 1, 2⟩
  let some (net, fee) := Checked.run Checked.payment terms | throw (IO.userError "fee computation")
  for (expiry, now) in [(0,100),(100,99),(100,100),(100,101)] do
    let seeds ← if now == 101 then paths 100 100 initial else pure initial
    let states ← paths expiry now seeds
    for (s, path) in states do
      let prefixCode := path.foldr (fun op acc => 256 * acc + op) 0
      for (cmd, k) in commands.zipIdx 1 do
        let result := Payment.run s expiry now cmd
        let t := result.getD s
        let phase := match t.phase with
          | .pending => 1 | .paid => 2 | .finalized => 3 | .voided => 4
        let held := Escrow.held {terms, status := t.phase}
        let settled := t.phase == .finalized
        emitRow "payment" [expiry, now, prefixCode, k, result.isSome.toNat, phase, t.signedA.toNat,
          t.signedB.toNat, t.voided.toNat, held, if settled then net else 0, if settled then fee else 0,
          t.askedA.toNat, t.askedB.toNat]

-- Five independent agreements use one token, different face amounts, and
-- fee configurations that change again before the first call. The final
-- agreement exempts the recipient because the platform is the recipient.
def pooled : IO Unit := do
  let fees : Array Fees.Terms := #[
    ⟨10000 * 10^6,10,1000,1,2⟩, ⟨10000 * 10^6+1,37,1000,1,3⟩, ⟨100,100,1000,1,2⟩,
    ⟨12345,0,1000,1,3⟩, ⟨11,1000,1000,1,1⟩]
  let mut agreements := Array.replicate 5 ({} : Agreement)
  let mut pool : Escrow.Pool :=
    {entries := fees.toList.map (fun t => Settlement.entry t {}), balance := 7}
  let mut balances := #[0,0,0,0]
  let mut now := 99
  let steps : List (Nat × Nat) :=
    [(0,2),(1,1),(1,2),(2,1),(3,2),(0,1),(2,3),(0,8),(1,4),(4,1),(4,3),(0,9),(0,4),
     (3,11),(1,4),(2,10),(0,10),(0,10),(3,2),(3,0),(3,4),(3,11),(3,11),(4,4)]
  for (i,k) in steps do
    if k == 0 then
      now := 101
      continue
    let some cmd := commands[k-1]? | throw (IO.userError "unknown action")
    let some f := fees[i]? | throw (IO.userError "unknown terms")
    let some s := agreements[i]? | throw (IO.userError "unknown agreement")
    let some p := Checked.run Checked.payment f | throw (IO.userError "invalid fee")
    let result := Payment.run s 100 now cmd
    if let some t := result then
      let inCash := Settlement.credit cmd f
      let outCash := Settlement.debit cmd f p s t
      pool := Settlement.replace pool (pool.entries.take i) (pool.entries.drop (i+1))
        (Settlement.entry f s) (Settlement.entry f t) inCash outCash
      if t.phase == .finalized then
        balances := balances.set! f.recipient (balances[f.recipient]! + p.1)
        balances := balances.set! f.platform (balances[f.platform]! + p.2)
      agreements := agreements.set! i t
    unless pool.total == Escrow.due pool.entries && pool.balance == pool.total + 7 do
      throw (IO.userError "inconsistent payment pool")
    let statuses := agreements.toList.map fun a =>
      match a.phase with
      | .pending => 1 | .paid => 2 | .finalized => 3 | .voided => 4
    emitRow "pooled" ([i,k,now,result.isSome.toNat,pool.total,pool.balance,
      balances[1]!,balances[2]!,balances[3]!] ++ statuses)

end Paid

namespace Tracker
open Lots

-- Attach, detach, backfill, mint, assign, void, unvoid, label, mark, sync.
-- A printer has four known holders and two valid, unexpired credentials.
-- The expected result is a fresh recount of all observed lots after each action.
def trace : IO Unit := do
  let mut scan : Scan := {}
  let mut lots : Array Lot := #[]
  let mut known : Array Lot := #[]
  let mut marks : Array Bool := Array.replicate 5 false
  let steps : List (Nat × Nat × Nat) :=
    [(0,0,0),(3,0,1),(7,0,1),(3,1,1),(3,2,2),(3,3,3),(3,4,4),(7,2,1),
     (7,1,1),(8,1,1),(8,1,0),(5,0,0),(6,0,0),(4,0,4),(9,0,0),(9,0,0),
     (5,3,0),(6,3,0),(4,1,2),(7,1,1),(7,2,0),(5,2,0),(5,1,0),(6,2,0),
     (1,0,0),(8,3,1),(3,5,3),(0,0,0),(2,0,0),(2,2,0),(3,6,1),(9,5,0),
     (7,4,1),(2,1,0),(2,20,0),(2,10,0),(6,1,0),(8,3,0),(7,5,1),(7,3,1),
     (4,5,4),(4,3,2),(4,2,1),(1,0,0),(0,0,0),(2,3,0),(2,4,0)] ++
    ((List.range 16).flatMap fun i =>
      [(7,i%7,i%2),(5,i%7,0),(6,i%7,0),(8,i%4+1,i%2),(9,i%7,0)])
  for (op,i,n) in steps do
    if op == 0 then
      scan := attach scan (some lots.size)
      known := Array.replicate lots.size {}
    else if op == 1 then
      scan := {scan with attached := false}
    else if op == 2 then
      let start := scan.cursor
      scan := advance scan lots.size i
      for j in [start:scan.cursor] do
        let some x := lots[j]? | throw (IO.userError "lot missing")
        let some old := known[j]? | throw (IO.userError "row missing")
        known := known.set! j (sync old x.owner x.live)
    else if op == 8 then
      marks := marks.set! i (n == 1)
    else
      if op == 3 then
        lots := lots.push ⟨n,true,0⟩
        known := known.push {}
      let some old := lots[i]? | throw (IO.userError "lot missing")
      let x := match op with
        | 4 => {old with owner := n}
        | 5 => {old with live := false}
        | 6 => {old with live := true}
        | _ => old
      lots := lots.set! i x
      if scan.attached then
        let some prev := known[i]? | throw (IO.userError "row missing")
        let l := if op == 7 then {prev with label := if n == 1 then x.owner else 0} else prev
        known := known.set! i (sync l x.owner x.live)
    let book := if scan.attached then known.toList else []
    let rows := [1,2,3,4].map fun who =>
      classify (count who book) ((who == 1 || who == 3) && !marks[who]!)
    let c := Holders.direct rows
    let totals := [1,2,3,4].flatMap fun who =>
      let v := count who book
      [v.live, v.plan]
    emitRow "tracker" ([op, i, n, scan.attached.toNat, scan.generation, scan.cursor, scan.target,
      (ready scan).toNat, c.total, c.nonAccredited, c.excludingPlan, c.nonAccreditedExcludingPlan] ++ totals)

end Tracker

namespace Fungible
open Cyber.Scrip

-- Operations 0..4 are mint, burn, transfer, forced transfer and forced burn.
-- 5 sets cap, 6 freeze, 7 hook result, 8..10 disable freeze, transfer or burn.
def trace : IO Unit := do
  let mut flags : Features := ⟨true,true,true⟩
  let mut cap := 0
  let mut holders := 0
  let mut hooks := true
  let mut balances := #[0,0,0,0]
  let mut frozen := #[false,false,false,false]
  let steps : List (Nat × Nat × Nat × Nat) :=
    [(5,0,0,1),(0,0,1,2),(2,1,2,1),(3,1,2,1),(0,0,3,1),(1,1,0,1),(2,2,1,1),
     (5,0,0,0),(0,0,2,5),(6,2,0,1),(2,2,2,0),(2,2,2,1),(1,2,0,1),(3,2,1,3),
     (7,0,0,0),(0,0,1,1),(3,1,3,1),(4,2,0,1),(3,1,1,0),(8,0,0,0),(6,1,0,1),
     (7,0,0,1),(2,3,1,1),(0,0,2,3),(2,2,3,4),(9,0,0,0),(10,0,0,0),(3,2,1,1),
     (4,2,0,1),(0,0,1,4),(0,0,3,4)] ++
    (List.range 48).flatMap (fun i =>
      [(5,0,0,i%4),(2,i%3+1,(i+1)%3+1,i%5),(1,(i+1)%3+1,0,i%3),(0,0,i%3+1,i%4)])
  for (op,src,dst,n) in steps do
    let a := balances[src]!
    let b := balances[dst]!
    let free := !flags.freeze || (!frozen[src]! && !frozen[dst]!)
    let viewOK := preview cap holders (src != 0) (dst != 0) (src == dst) a b n free hooks
    let mut ok := true
    if op ≤ 4 then
      let approved := match op with
        | 3 => flags.transfer
        | 4 => flags.burn
        | _ => allowed cap holders (src != 0) (dst != 0) (src == dst) a b n free hooks
      ok := approved && (src == 0 || a ≥ n)
      if ok then
        holders := updateCount holders (src != 0) (dst != 0) (src == dst) a b n
        if src != dst then
          if src != 0 then balances := balances.set! src (a-n)
          if dst != 0 then balances := balances.set! dst (b+n)
    else if op == 5 then cap := n
    else if op == 6 then
      ok := flags.freeze
      if ok then frozen := frozen.set! src (n != 0)
    else if op == 7 then hooks := n != 0
    else flags := disable flags (if op == 8 then .freeze else if op == 9 then .transfer else .burn)
    let all := balances.toList.drop 1
    unless (all.filter (· > 0)).length == holders do throw (IO.userError "holder count mismatch")
    emitRow "scrip" ([op,src,dst,n,viewOK.toNat,ok.toNat,cap,holders,slots cap holders,all.sum,
      flags.transfer.toNat,flags.burn.toNat,flags.freeze.toNat] ++ all)

end Fungible

namespace Weighted
open Tally

inductive Act where
  | mint (id : Nat)
  | sync (id : Nat)
  | void (id : Nat)
  | restore (id : Nat)
  | set (id owners : Nat) (us : Bool) (expiry : Nat)
  | batch (ids : List Nat)
  | warp (time : Nat)

def trace : IO Unit := do
  let mut now := 100
  let mut d := 0
  let mut totals : Totals := {}
  let mut rows : Array Row := Array.replicate 5 {}
  let mut facts := Array.replicate 5 (0, false, 0)
  let steps : List Act :=
    [.set 1 9 false 110, .set 2 5 false 120, .set 3 4 true 170, .set 4 0 false 140,
     .sync 1, .mint 1, .mint 2, .mint 3, .mint 4, .warp 109, .warp 110, .warp 111,
     .set 1 0 false 130, .sync 1, .batch [], .batch [1,2], .batch [1,1,4],
     .batch [4,2,1], .batch [1,2,4], .set 2 0 true 160, .sync 2, .warp 120,
     .batch [1,4], .void 1, .sync 1, .batch [4], .void 4, .restore 1, .restore 4,
     .set 1 1 true 150, .set 4 3 true 160, .batch [1,2,3,4]] ++
    (List.range 12).flatMap (fun i =>
      let id := i%4+1
      [.set id (i%5) (i%3==0) (160+i), .sync id, .void id, .restore id,
       .batch [2,1], .batch [1,2,3,4], .warp (160+i)])
  for act in steps do
    let (op, j, n, isUS, e, ids) := match act with
      | .mint i => (0, i, 0, false, 0, [i])
      | .sync i => (1, i, 0, false, 0, [i])
      | .void i => (2, i, 0, false, 0, [i])
      | .restore i => (3, i, 0, false, 0, [i])
      | .set i v dom t => (4, i, v, dom, t, [])
      | .batch xs => (5, xs.foldr (fun x acc => x + 10 * acc) 0, 0, false, 0, xs)
      | .warp t => (6, 0, 0, false, t, [])
    if op == 4 then facts := facts.set! j (n, isUS, e)
    if op == 6 then now := e
    let mut scanned : List Row := []
    for id in ids do
      let (owners, domestic, expiry) := facts[id]!
      let old := rows[id]!
      let seed := if op == 0 || op == 3 then {weight := 1 : Row} else old
      let new := if op == 2 then ({} : Row) else sample seed owners domestic expiry
      rows := rows.set! id new
      totals := delta totals old new
      d := deadline d totals new
      scanned := scanned ++ [new]
    if op == 5 && decide (ids.Pairwise (· < ·)) &&
        (sum scanned).foreign == totals.foreign && totals.foreign > 0 then
      d := minimum scanned
    unless sum rows.toList == totals do throw (IO.userError "inconsistent tally")
    emitRow "tally" [op, j, n, isUS.toNat, e, now, totals.weight, read totals d now, d]

end Weighted

namespace Extensions
open Layers

-- Codes 0,1 are unset, 2,3 explicitly empty and 4,5 a single value.
-- Odd codes request overwrite. Rotate through different codes for each
-- list to distinguish the four overwrite flags in the actual decoder.
def layer (code id : Nat) : Layer Nat :=
  ⟨if code < 2 then none else if code < 4 then some [] else some [id], code % 2 == 1⟩

def contributorsCode (a b c off : Nat) :=
  let values := merge (layer ((a+off)%6) 1) (layer ((b+off)%6) 2) (layer ((c+off)%6) 3)
  values.foldl (fun n i => n * 10 + i) 0

def overrideCode (a b c : Nat) (enabled : Nat → Bool) :=
  let o := fun v n => if enabled v then some n else none
  (scalar (o a 1) (o b 2) (o c 3)).getD 0

def layers : IO Unit := do
  for a in [:6] do
    for b in [:6] do
      for c in [:6] do
        emitRow "layers" ([a,b,c,overrideCode a b c (· ≥ 2),overrideCode a b c (· % 2 == 1)] ++
          (List.range 4).map (contributorsCode a b c))

def validate : IO Unit := do
  let top := 2^256 - 1
  for partlyPaid in [false,true] do
    for total in [0,1,2,10,10000,top] do
      for paid in [0,1,2,9,10,10000,top-1,top] do
        let s : CertificateData := ⟨partlyPaid,paid,total⟩
        let fits := !partlyPaid || total == 0 || paid * 10000 ≤ top
        emitRow "cert" [partlyPaid.toNat,paid,total,(validCertificateData s).toNat,
          fits.toNat, if fits then percentage s else 0]
  -- Vary each dependent term around an admissible base, including absent
  -- and complete conversion data and two distinct nonzero dividend tags.
  for i in [:128] do
    let term := fun j => (i.testBit j).toNat
    let convertible := i.testBit 0
    let s : SeriesTerms :=
      ⟨3, 1, convertible, term 1, term 2, i.testBit 3,
       i%3, term 4, term 5, (i/2)%3, term 6, false, 0, 0⟩
    for t in [s, {s with authorizedShares := 0}, {s with parValue := 0},
              {s with
                dividendType := 1, liquidationPreferenceType := 2, participationCap := 1
                isRedeemable := true, redemptionPrice := 3, redemptionType := 2},
              {s with dividendType := 1, liquidationPreferenceType := 0, participationCap := 0},
              {s with redemptionPrice := 1}, {s with redemptionType := 1}] do
      emitRow "series" [t.authorizedShares,t.parValue,t.isConvertible.toNat,t.conversionPrice,
        t.targetConversionSeriesIdBytes,t.hasMandatoryConversion.toNat,t.dividendType,t.dividendRate,
        t.dividendAccrualStartDate,t.liquidationPreferenceType,t.participationCap,t.isRedeemable.toNat,
        t.redemptionPrice,t.redemptionType,(validSeriesTerms t).toNat]
  for i in [:64] do
    let term := fun j => (i.testBit j).toNat
    let s : SAFOData := ⟨1,1000000,i.testBit 0,term 1,i.testBit 2,
      if i.testBit 3 then 2 else 0, term 4,0,0,1000000*term 5,0⟩
    for t in [s,{s with schemaVersion := 2},{s with minProjectReserve := 1000001},
              {s with unlockingCliffPercentage := 1000001},{s with unlockingPeriod := 1},
              {s with unlockingCliffPeriod := 1},{s with unlockingIntervalType := 4},
              {s with unlockStartTimeType := 1}] do
      emitRow "safo" [t.schemaVersion,t.minProjectReserve,t.outsideDateEnabled.toNat,t.outsideDate,
        t.hasUnlockParameters.toNat,t.unlockStartTimeType,t.unlockStartTime,t.unlockingPeriod,
        t.unlockingCliffPeriod,t.unlockingCliffPercentage,t.unlockingIntervalType,(validSAFOData t).toNat]
  for (n,d) in [(0,1),(1,0),(1,1),(2,1),(1,2),(3,7),(7,3),(top,1),(1,top)] do
    for units in [1,3,top] do
      for price in [1,5,top] do
        let ok := n != 0 && d != 0 && n != d && units*n ≤ top && price*d ≤ top
        let (newUnits,newPrice) := if ok then splitPair units price n d else (0,0)
        emitRow "split" [n,d,units,price,ok.toNat,newUnits,newPrice]

end Extensions

-- Each timed EOI deposits and commits 100 base units. Mark the minimum,
-- then try settlement, owner rejection or investor recall around expiry.
def minimumTests : IO Unit := do
  let expiry := 604800
  for price in [Round.wad, 3 * Round.wad] do
    for now in [expiry - 1, expiry, expiry + 1] do
      for action in [0, 1, 2] do
        let reason :=
          if action = 0 then if now ≤ expiry then 0 else 1
          else if action = 2 && now < expiry then 2
          else if Round.releaseAllowed true now expiry then 0 else 3
        let after :=
          if reason ≠ 0 then Minimum.sample
          else if action = 0 then Minimum.settle Minimum.sample [0] 100 6 price
          else Minimum.refund Minimum.sample [0] 100
        emitRow "minimum" [price, now, action, reason, after.book.raised, after.book.total,
          after.released + after.dust]

def main : IO Unit := do
  payments
  indices
  roles
  switches
  VaultTrace.vault
  Trades.replay
  Trades.quotes
  allocations
  minimumTests
  Paid.cases
  Paid.pooled
  Tracker.trace
  Fungible.trace
  Weighted.trace
  Extensions.layers
  Extensions.validate
