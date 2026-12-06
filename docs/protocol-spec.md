# DPB Protocol v1

## Discovery
Bonjour service `_dpb._tcp`, TCP port 47800. Manual IP is the fallback.

## Pairing
The gateway generates a 20-symbol Crockford base32 code (100 random bits), typed once into the iPhone.
It is never sent over the network. A new code revokes the old one.

## Session (Wi-Fi)
1. Server sends `DPB1` + 16 random bytes. Client sends 16 random bytes.
2. Keys: HKDF-SHA256(code, salt = serverNonce|clientNonce, info = "DPB1 c2s" or "DPB1 s2c"), 32 bytes.
3. Frames: uint32 big-endian length, AES-256-GCM ciphertext + 16-byte tag. Nonce = 4 zero bytes + uint64 frame counter, per direction.
4. The first client frame must be `hello`; decrypting it authenticates the client. Any bad frame closes the connection.

## Messages (UTF-8 JSON)
| Direction | type | fields |
|---|---|---|
| C→S | hello | name |
| C→S | sync | since (last sequence number) |
| C→S | status.get, ping | |
| C→S | contacts.get | hash (of the copy held by the client) |
| C→S | ussd.send | id, ts, code |
| C→S | sms.send | id, ts, to, body |
| C→S | call.dial | id, ts, number |
| C→S | call.answer, call.end | id, ts |
| S→C | welcome | lastSeq |
| S→C | event | seq, kind (`sms`, `sms.status`, `call`, `ussd`), data |
| S→C | sync.done | lastSeq |
| S→C | status | device, battery, charging, carrier, simReady, roaming, internet, callState, can* |
| S→C | result | ref, cmd, ok, code, duplicate? |
| S→C | contacts | hash, part, parts, items [{n, p[]}] (100 per frame) |
| S→C | contacts.same, contacts.denied, contacts.changed | |
| S→C | pong, error | code |

## Reliability
- Events are stored before sending; live events start only after `sync`, with no gap.
- Command ids are recorded before execution: a repeated id never executes twice. A crash in between yields `unknown_outcome`.
- Commands older than 5 minutes are refused (`expired`). The iPhone never resends automatically.

## BLE alerts
Service `7a1d0001-5b1e-4c8a-9d5f-2f6b1c9e4a10`, notify characteristic `7a1d0002-...`.
Packet: 12-byte random nonce + AES-256-GCM of `{"k":"sms|ringing|offhook|ended","n":number,"q":seq,"t":ms}`.
Key: HKDF(code, salt "DPB1", info "DPB1 ble"). No message text. Alerts older than 120 s or with an old `q` are ignored.
