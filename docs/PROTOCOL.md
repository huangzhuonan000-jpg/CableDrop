# CableDrop wire protocol v1

CableDrop uses a byte stream over a USB-connected iPhone. Bundle identifiers are installation settings. Every build uses the same service name, `CableDrop`, and the integer protocol version `1`.

## Finding the receiver

The Mac opens the Unix-domain socket at `/var/run/usbmuxd`. A usbmux request has four little-endian UInt32 fields followed by an XML property list. The fields are total packet length including the 16-byte header, usbmux protocol version `1`, plist message type `8`, and a request tag. The response must echo the tag.

1. Send a plist with `MessageType = ListDevices`. Keep USB devices, matching available product information against the USB registry. Wireless entries are excluded.
2. On a fresh mux socket, send `MessageType = Connect`, the selected transient `DeviceID`, and `PortNumber` encoded in network byte order. The app’s port is **49321**. A `Result` with `Number = 0` turns this socket into the application byte stream.
3. The iPhone listener binds only to `127.0.0.1:49321`. macOS probes each wired candidate and validates the application handshake. A remembered selection uses the stable device identifier locally. Reconnecting obtains a fresh transient mux ID.

## Application frames

| Part | Encoding |
| --- | --- |
| Length | 4-byte **big-endian** unsigned length of the JSON body, from 1 through 65,536 bytes |
| Body | Exactly that many bytes of UTF-8 JSON; field order is immaterial |
| File bytes | Raw bytes directly after the ready response, with no per-block headers or terminator |

The 4-byte application prefix and the 16-byte usbmux header have different byte orders. Both ends read exactly the required byte count regardless of how the socket fragments or coalesces writes. Dates in JSON use Swift’s default reference date, seconds since 2001-01-01 00:00:00 UTC. Optional fields may be omitted.

## Handshake

The first frame on **every** connection, including file and benchmark connections, is a hello.

```json
{"command":"hello","service":"CableDrop","version":1}
```

The phone checks the command, service and exact version, then replies with `service`, `version`, the current device `name` and optional provisioning-profile `expiry`. The sender checks the same service and exact version. A discovery probe can now close. A transfer sends one offer on this connection. A mismatched peer never enters the file phase.

## File offer and resume

```text
Mac                                         iPhone
hello ------------------------------------>
     <------------------------------------- status
offer ------------------------------------>
     <------------------------------------- ready(id, offset) or done(id, receipt)
bytes[offset ..< size] ------------------->
end(id, sha256) -------------------------->
     <------------------------------------- done(id, receipt) or failed(id, problem)
```

An offer contains `version`, `id`, `name`, `size` (positive Int64 bytes), `benchmark` and `sha256`. Digests are 64 lowercase hexadecimal characters. A filename is one component of up to 255 UTF-8 bytes. The sender computes the media transfer ID as SHA-256 of the UTF-8 string `<sha256>/<decimal byte count>/<filename>`. A remux uses the final MP4 name and contents. Benchmarks hash a fresh random UUID string to obtain a new ID for each stream.

The phone checks for a matching committed receipt, then for a matching staged offer. A committed transfer returns `done` immediately. For a partial file it returns `ready` with its actual on-disk byte count. The sender checks that the offset lies within the offered size and seeks to that byte. Both ends use bounded buffers (normally 1 MiB). Reconnecting the same phone and resending the same file repeats the handshake and offer. If iOS has reclaimed the partial file, the offset is zero.

## Integrity, commit and errors

1. The sender finishes the raw stream with a framed end object containing `kind = end`, the transfer ID and the original SHA-256.
2. The phone hashes the entire staged file, including any resumed prefix, and compares byte count, ID and digest. A mismatch discards the partial file and produces a failed reply.
3. For media, the phone requests PhotoKit add-only access. Before committing, it writes a pending journal record. After PhotoKit confirms the save, it atomically records the receipt, generates a small local preview if possible, and removes the staged original.
4. A `done` receipt contains `id`, `bytes`, `sha256`, `destination` (`libraryAddOnly` or `benchmark`) and nonnegative `photoSeconds`. The Mac verifies the receipt before marking the queue item complete. If the last acknowledgement was lost, the stored receipt answers the retry. An interrupted, indeterminate Photos commit is held for inspection.
5. A `failed` reply can carry a localizable `problem` with a message `key` and string `arguments`. Ordinary failures allow a retry. After link loss the receiver retains a valid partial file. The menu bar queue remembers its device, and the CLI retries a lost transfer for up to three minutes.

A phone accepts one regular media writer at a time. Benchmark streams start at zero, hash incoming bytes in memory, and discard them without adding anything to Photos or history. The hash detects a damaged transfer. The USB pairing and local socket determine who can reach the receiver.
