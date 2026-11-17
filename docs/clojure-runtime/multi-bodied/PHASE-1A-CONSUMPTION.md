# Phase 1a consumption review — STAGED (not started)

Lane `lane-m/multi-bodied-cohost`, successor seat, 2026-11-09.
Purpose: every consumption decision taken in advance, so Phase 1a
starts the moment `lane-m/eve-letgo` declares its 1a-consumable
adapter set ready. Sources read firsthand at staging time:
eve-letgo STATUS-EVE-LETGO.md STATUS 1–5 at its tip `45249a78`;
this lane's STATUS banks 1–8; MULTI-BODY-PLAN.md (plan of record).

## The consumable set — what eve-letgo is building

Banked on lane-m/eve-letgo (read-back verified there):

| piece | path (in Eve's tree) | state at staging |
|---|---|---|
| evenative extensions | `eve/impls/let-go/evenative/region.go` + `wait_futex_linux.go` + `wait_poll_other.go` | BANKED — i64 load/store/CAS/add, exchange32, bulk bytes, fd I/O, CRC-32, num-cpu, msync `sync!`, create-exclusive!/ensure-parent-dir!; diff vs the release original verified PURELY ADDITIVE there; wait/notify = real Linux futex on the mapping (first user-space-registry design replaced before any proof ran on it) |
| region adapter | `eve/adapters/region/letgo/src/eve/region.lg` | BANKED — LgRegion: IMemRegion + IHostAtomics + ISyncableRegion; heap + MAP_SHARED constructors |
| process adapter | `eve/adapters/process/letgo/src/eve/process.lg` | BANKED — create-exclusive!/ensure-parent-dir! on the natives (the disk-domain creation blockers); on-process-exit! refused by design (hygiene; domains are built to be re-opened after a death) |
| thread adapter | `eve/adapters/thread/letgo/src/eve/thread_host.lg` | BANKED — goroutines; driving `{:wake :futex …}`; NO binding-frame conveyance (let-go host fact; completion stubs frames to {}) |
| journal-file adapter | `eve/adapters/journal-file/letgo/src/eve/journal_file.lg` | BANKED — EVJ1 over fd natives + fcntl lock + in-process busy flag; mirrors the Java adapter |
| hosts.edn step A | `eve/hosts.edn` `:lg` roots | LANDED — slab-io/protocol, coll/protocols, slab/heap, region/letgo, int32/portable, thread/letgo |
| types adapter | `eve/adapters/types/letgo/…` | NOT WRITTEN — by that lane's design it follows job4 part 3's dialect answers (Q2 extend-type route, Q3 IDeref resolution, Q5 deftype expansion, Q9 print-method, Q10 mutable fields) |
| hosts.edn step B | `eve/hosts.edn` `:lg` += types/letgo + journal-file/letgo | NOT LANDED — **its landing is the declaration trigger** |
| proof | `bb test:lg` (runner `eve/test/eve/runner/lg_main.lg`) | NOT RUN — PROVE 1 rides job4's build |

Established asymmetry (eve-letgo STATUS 5, firsthand there):
let-go's host-completion has NO set-type-equality!/set-coll-dispatch!
hooks (it is a core-name completion), so `=`, hash and collection
access ride let-go's own protocol dispatch. This lane consumes the
types adapter as declared; no parallel design here.

## The declaration signal

eve-letgo's STATUS 5 NEXT states it plainly: on hosts.edn step B
landing, that lane flags "the multi-body lane's Phase-1a consumable
set READY" in STATUS-EVE-LETGO.md. This lane reads that file at
every bank; the READY flag is the trigger. job4 (its combined
baseline + mechanism + dialect proof) stands "awaiting-slot — grok
committed 8/5" at the job-agent door at staging time; its part-2
verdicts (R2 cross-process CAS count exactly 2000, T1 1000
ticks / 4 exits, J1 journal scan epoch 7 untorn) are the region
layer's cross-process evidence.

## Consumption procedure — ready to execute on the flag

1. **Pin and fetch.** Record the eve-letgo tip at declaration;
   fetch the set's paths via the API route.
2. **Base-divergence control.** This lane's Eve is the coordinator
   tree @ `0c365c8f`; eve-letgo bases on the release pin
   `4eb6de009951`. Before overlaying, diff
   `eve/impls/let-go/evenative/region.go` (and any other file both
   trees carry) against THIS tree's copies. eve-letgo verified its
   diff purely additive against the RELEASE original; the same
   check re-runs against the coordinator tree. Any non-additive
   conflict stops consumption and is reported in both lanes'
   STATUS — never resolved by guessing.
3. **Overlay + verify.** Land the adapter dirs, evenative files
   and the `:lg` hosts.edn roots on a consumption commit on this
   branch; verify hosts.edn parses and the `:lg` root set matches
   the declared set exactly.
4. **Suite gate.** Build lg-eve from THIS tree and run `bb
   test:lg`. If PROVE 1 is already green on eve-letgo at the same
   set, cite it; a red suite here stops consumption (reported,
   not worked around).
5. **Seat hosting variant.** Write `cohost.atom-eve-file` for
   the `:lg` seat (cohost's `hosts/lg.lg`), mirroring the JVM and
   basilisp file-domain variants: registry domain + sharded
   `prog-%04d` domains + counter-atom occupancy + close-hosting! +
   root-digests. Unseated tiers throw a named ex-info (the `:lpy`
   `:net` precedent), never a guess.
6. **Join the Phase-0 program.** The `:lg` body opens the same
   domain directory as the JVM body; independent digest via
   `eve.digest/compute-digest` over canonical codec bytes at a
   quiesced, epoch-checked root (seal as cross-check — the Phase-0
   digest rule, unchanged); one `cohost.bodies/call` round-trip
   with the `:lg` body serving. Bank the verdict in STATUS.

## Named risks, priced in advance

- **Red mechanism set.** If job4 lands red on R2/T1/J1, the set is
  not consumed until eve-letgo fixes its own layer — a consumed
  red mechanism would poison every downstream digest.
- **Base divergence** (step 2) is the expected friction, not an
  exception: the two Eve bases diverged before either lane
  started.
- **PROVE 1 ordering.** Consumption (overlay + hosting + program
  join) can proceed on the declaration, but the 1a VERDICT waits
  for a green shared-suite run on a tree carrying the set.
- **1b is not consumption.** let-go as a wasip1 command with its
  region natives forwarded to the embedder's fixed `eve.region`
  import group stays this lane's Phase 1b, after 1a proves.
