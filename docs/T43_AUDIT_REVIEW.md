# T-43 Chunk Network Snapshot Audit

Status: **static review completed; runtime/network validation remains pending**.

## Scope

This pass is intentionally limited to the chunk snapshot lifecycle and its checksum path:

1. Prevent repeated initial snapshot requests for a loaded client chunk.
2. Recover the request guard after a rejected snapshot so later checksum audits can retry.
3. Avoid an unnecessary combined-array allocation while validating a received snapshot checksum.

## Findings and changes

### Request deduplication

- `WorldManager._network_snapshot_requested_chunks` tracks the initial client snapshot request by chunk coordinate.
- The guard is cleared when a chunk unloads and when the world level/seed is reset.
- A rejected snapshot previously left the guard set for the loaded chunk. The client therefore could not request the initial snapshot again through the normal load path.
- `main.gd::_on_network_chunk_snapshot_received` now releases that guard on rejection. A later checksum audit can detect the remaining mismatch and request authoritative state again.
- The recovery is intentionally audit-driven; it does not immediately retry a malformed/rejected response in a tight loop.

### Checksum allocation

- `ChunkData.build_network_checksum()` hashes the four canonical packed arrays in their defined order.
- Snapshot validation now feeds those arrays to `HashingContext` individually instead of concatenating them into a temporary `PackedByteArray`.
- Snapshot application still validates coordinates, all array lengths, and checksum before copying validated arrays into live chunk state.

## Existing protections retained

- Periodic client checksum audit is interval-throttled and spread over a bounded batch of loaded chunks.
- Only one checksum request is tracked as pending per chunk at a time.
- Snapshot payload validates level, world seed, generator version, coordinate range, array dimensions, and checksum.
- The host validates that snapshot/checksum request senders are ready peers before emitting request signals.
- Snapshot arrays are duplicated on creation and on application to keep network payload/state ownership separate.

## Validation status

- Static source review and targeted edits completed.
- Godot parser/headless checks and host-client multiplayer execution were **not run in this pass**.
- Remaining runtime cases for a dedicated regression pass:
  - checksum mismatch → snapshot repair → next checksum matches;
  - malformed/rejected snapshot → guard released → later audit retries;
  - chunk unload/reload and level/seed reset clear request/pending state;
  - simultaneous chunk load and checksum audit do not cause duplicate repair requests;
  - checksum equality across host/client for identical canonical arrays.

## Closure boundary

T-43 is considered **closed for this bounded static pass**, not certified by live multiplayer testing. Reopen only for a reproducible defect, a failed targeted regression, or protocol changes to chunk snapshot format/lifecycle.
