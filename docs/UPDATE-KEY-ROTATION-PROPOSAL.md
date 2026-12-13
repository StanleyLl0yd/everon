# Update key rotation proposal — deferred

Status: deferred by owner decision on 2026-12-10. Retain the single RSA-3072 key for 3.3.0; this is a future design option, not an implementation task or release blocker. No change to production trust anchors, wire protocol, signing environment or release workflow authorization. Preserve independent encrypted offline backups and the required authorized production signing dry-run.

## Availability and compromise are different

A second embedded RSA-3072 public key enables recovery if the primary private key is lost. Accepting either key does not revoke a compromised primary key: any installed client that still trusts that key may accept malicious signed metadata. An attacker possessing either private key can authorize a newer signed release in that trust model. A backup key alone is not a full compromise-recovery protocol.

## Proposed minimal two-key trust set

1. Generate a separate RSA-3072 / exponent 65537 backup key offline. Owner keeps its private part encrypted, offline, independently backed up, and outside CI. Do not reuse the primary key or put backup material in the repository.
2. Embed both public moduli in the same canonical source shared by Windows and macOS. Require exactly two distinct canonical RSA-3072 values, fail closed for absent/malformed/duplicate keys. Keep the existing primary key until the transition is deployed.
3. Preserve the existing six-line everon-update-v1 manifest and 384-byte signature format. Authenticate exact bytes with either embedded key, before trusting metadata. No network-supplied key, algorithm selection, unsigned metadata or downgrade. A single signature remains sufficient; no wire format expansion is necessary.
4. Signer identifies the supplied private key by exact equality to one of the pinned public moduli, rejects all other keys, signs once, then independently verifies against the same embedded trust set. Protected normal release signing remains primary-only; reserve activation requires a separate explicit owner operation.
5. Existing single-key clients must receive a transition release signed by the primary while it remains available. Clients that have not installed that transition cannot authenticate a backup-only release. Prefer deploying the two-key trust set in the first updater-capable release if approved before that release; otherwise document the transition.
6. In case of primary key loss after migration, owner activates the reserve for a new numbered release. That release may embed a replacement primary and a new backup after separate review; never alter existing release assets or tags.
7. For suspected compromise, immediately stop publication, revoke access to the release/signing environment, and issue security guidance. A reserve-signed newer release can remove the compromised pin for clients that safely install it, but cannot protect clients that still trust the compromised key. A stronger scheme (independent offline root signing a monotonic key policy or threshold signatures) requires an explicitly approved protocol design and migration. Do not claim cryptographic revocation from the simple two-key scheme.

## Acceptance before implementation can merge

Native Windows x64/ARM64 and macOS tests: primary-only signature accepted, reserve-only signature accepted, unrelated key rejected, malformed/duplicate pins rejected, altered signature/manifest/payload rejected, downgrade and same-version rejection unchanged. Test release signer and verify-only with both keys, wrong private key, exact artifact hash and source identity. Keep temporary keys isolated, prove production binaries never receive them. Test transition from a single-key client using primary and from dual-key clients using either. Never publish or invoke production signing during development.

Owner decision: defer this proposal. Reopen only on demonstrated need and explicit owner approval. No implementation authorized.
