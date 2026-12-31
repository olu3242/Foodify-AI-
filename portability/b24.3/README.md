# B24.3 — transactional persistence, integrity and recovery

**Synthetic branch only. B08.1 HOLD.** This is a separate normalized certification model, not a replacement for the authoritative Foodify identity host or D1 state. It is not connected to the deployed application. The existing Vercel connectivity probe and portable runtime receive no permissions to this schema. No live draws, payments, food credit or notification delivery are enabled.

## Deployment procedure

1. Independently verify the existing synthetic staging database, marker and zero application rows. Create a dedicated child branch. Verify its project, explicit parent and non-default status before every write. Do **not** apply these scripts to the parent/default branch, any production project, or an existing branch containing data.
2. Using the branch-specific migrator, apply `001-persistence.sql` and `002-food-only-hardening.sql` in separate atomic transactions. The `-- unit` separators support the managed SQL transaction API. Do not execute against a pooled session.
3. Apply `003-certify.sql` once to the otherwise empty certification schema. It persists only invented fixture records. No passwords or real identities are defined. The eight NOLOGIN database roles represent seven personas plus one opposing-tenant consumer; they are exercised with SET LOCAL ROLE by the trusted migrator. This is not independent identity, MFA or physical device certification.
4. In two independent transactions as the merchant role, race `redeem` for redemption-a and redemption-b (each 7,000 synthetic cents, card holds 10,000). Exactly one commits. The other must fail for insufficient balance; no partial writes. Authorize redemption-c (2,000 cents, category food), then race two requests with the same redemption ID. One commits and the other returns replay. Final balance 1,000; ledger net 1,000; three entries, two completed redemptions.
5. Run `004-reconcile.sql` as migrator: compare independent ledger and funding totals, redemption correspondence, audit sequence and SHA-256 chain, all 11 forced-RLS tables, existing runtime denial and persistent HOLD. Preserve the canonical manifest hash and WAL position in restricted certification evidence.
6. Commit a new harmless synthetic proposal after the checkpoint. Create a **new** recovery branch from the recorded source WAL position, never reset/delete the source or change the default branch. Run the same reconciliation on recovered branch; require exact manifest SHA-256 match with checkpoint and difference from later source state. Verify tenant and persona boundaries after restoration. Record elapsed time as a drill measurement, not an SLA.
7. Keep both branches isolated and review retention before expiry/cleanup. Do not change Vercel secrets, production aliases, identity configuration, runtime credentials or access policy. Recovery cutover, independent encrypted exports and operating-scale failover require separate approval and tests.

## Controls and limitations

- Tenant-scoped authorization derives from PostgreSQL role membership, not a user-set tenant variable. Roles have only SELECT under scoped RLS and EXECUTE on the limited command API. Direct writes to ledger/audit are denied. Migration owner is trusted and can alter data/schema; hashes detect inconsistencies but do not provide independently anchored immutability.
- Integer simulated cents, case/funding approval, unique case credits, exact-payload idempotent credit replay, explicit food category, consumer authorization and merchant redemption, atomic state/audit commits. Outstanding authorizations do not reserve balances; final redemption rechecks funds. Category is a synthetic command field, not real retail SKU validation.
- Serializes commands per tenant to protect financial and audit invariants. Benchmark throughput and consider finer-grained locking before scale. Distinct tenant locks permit unrelated tenants to progress independently.
- Deterministic synthetic selection requires free entry and independent admin review; it is not a certified random draw and does not issue credits. Direct food access remains separate from optional entries or learning.
- Agent checkpoint/handoff uses revision CAS and independent human approval. No agent can approve itself. No application APIs connect to these roles until separately certified identity/mapping, MFA, real-device workflows and release review.
- This is a PostgreSQL persistence prototype with a repeatable fixture certification script; data migration from the prior JSON model, authenticated app wiring, full production backup/restore, monitoring, load testing and external compliance remain out of scope.
- GitHub fixture uses local disposable Postgres, not cloud secrets. Hosted WAL recovery must be exercised separately on the dedicated sandbox branch.

## Recovery decision

A verified clone is evidence that a specific checkpoint is recoverable. It is not an automatic failover, production RPO/RTO or full disaster recovery guarantee. Only an authorized human may approve restoration or cutover, with rollback and independent reconciliation. Keep B08.1 on HOLD.
