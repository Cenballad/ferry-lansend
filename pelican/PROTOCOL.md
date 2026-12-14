# Pelican LAN Transfer Protocol v1

Zero-server, peer-to-peer file transfer over one local network (same Wi-Fi / hotspot).
Two phones only; no relay, no cloud.

## Topology

`Send` = the phone that picked photos. It is always the **client**.
`Recv` = the phone that shows the QR code. It is always the **server** (listens on TCP 47821).

This inversion is deliberate: the receiver is the long-running, stationary role, so the
receiver owns the listening socket and never has to know the sender's address up front.

```
        Send (client)                        Recv (server)
        dials 192.168.x.y:47821  ────────►   ServerSocket(47821)
                                 ◄────────  hello {token, name, fingerprint}
        pair  {token, name}      ────────►
                                 ◄────────  ack
        offer {files...}         ────────►   (receiver decides, one at a time)
                                 ◄────────  accept {fileId, offset}
        chunk data (binary)      ────────►   spool to  .part  file
                                 ◄────────  progress {received}      (every N chunks)
                                 ◄────────  done {fileId, sha256} or fail {reason}
```

## Framing

Every message is one frame:

```
struct Frame {
  uint8  type;        // 1 = JSON control, 2 = binary chunk
  uint8  flags;       // reserved, 0
  uint16 reserved;    // 0, keeps the header 4-byte aligned
  uint32 length;      // payload byte count, big-endian
  byte[] payload;     // JSON (UTF-8) or chunk bytes
}
```

* Frames are **single-threaded request/response per file**. No interleaving, so a receiver
  can stream straight to disk without a reassembly buffer.
* Max control frame = 1 MiB (defense against a hostile LAN peer).
* Max chunk = 1 MiB; the sender uses 256 KiB so a 20 MB photo moves in ~80 chunks and a
  missed `progress` reply costs little.

## Pairing

The receiver renders a QR code containing:

```
pelican://pair?h=<ip>&p=47821&t=<token>&n=<device name>&f=<fingerprint>
```

* `token` is 6 random bytes (12 hex chars), cryptographically random, valid for the
  session and rotated whenever the receiver leaves the "waiting" screen.
* `f` is a short human-comparable fingerprint shown as 6 emoji/hex digits on both screens.
  Tapping the QR is not security; **comparing the fingerprint is**.
* Any peer that connects without the right token gets `deny` and the socket is closed.
  This stops a stranger on the same café Wi-Fi from pushing files into your gallery.

### Auto-discovery (same Wi-Fi, no QR)

The receiver additionally answers UDP broadcast on port 47822:

```
request:  {"pelican":"discover","v":1}                → 255.255.255.255:47822
reply:    {"pelican":"here","v":1,"n":"Pixel 7","p":47821,"f":"a1b2c3"}
```

Discovery deliberately does **not** leak the pairing token. A discovered peer still has to
show the fingerprint confirmation before the receiver accepts, or the user scans the QR.
This is the compromise between "it just works" and "nobody can push to me silently".

## Resume / 断点续传

* The receiver owns truth about partial files. Each file is written to
  `<name>.pelican-part` under the app's private spool dir and renamed on completion.
* `offer` carries, per file, `id, name, size, mime, sha256, modifiedMs`.
* The receiver replies `accept {fileId, offset, chunk}` where `offset` is how many bytes it
  already holds. The sender seeks and continues. This makes reconnects free.
* An interrupted connection leaves the `.part` file in place; the sender's session journal
  (JSON in app support dir) remembers `{fileId → deviceId}` so a re-pick resumes the same file.
* If the receiver has the whole file and the sha256 matches, it replies `complete`.

## Integrity

Per-file SHA-256 computed by the sender while streaming (single pass, no second read).
The receiver verifies on close; mismatch ⇒ file deleted, `fail {reason:"checksum"}`.
Chunk-level CRCs are unnecessary: TCP already provides that.

## Gallery index

The receiver appends one JSON line per accepted file to `index.jsonl`
(`id, name, savedPath, size, mime, fromDevice, receivedAtMs, width, height, durationMs`).
The timeline gallery reads this file — it is the only history store, and it never leaves
the device.

## Failure modes handled

| Situation | Behaviour |
| --- | --- |
| Wrong/expired token | `deny`, socket closed, sender shows "配对码已过期" |
| Wi-Fi drops mid-file | Both sides keep the `.part`; reconnect resumes at byte offset |
| Same file sent twice | Receiver detects full sha256 match, replies `complete`, no rewrite |
| Sender leaves mid-file | `.part` is preserved; offer on next connect resumes |
| Disk full | `fail {reason:"ENOSPC"}`, `.part` deleted, sender surfaces it |
| Two senders at once | Server handles one session at a time; second waits in accept backlog |

## 兼容性契约（新增端时按这一节执行）

这一节是**规范**，不是建议。新增一个端（例如桌面端）时，只要遵守这里，就能与手机端互通。

### 版本号

- 当前主版本：`v1`。
- 握手第一步交换 `v`。**两端主版本必须完全相等**，否则接收端立刻回
  `{"t":"deny","reason":"version","want":1}` 并关闭连接。
- 不做"尽力而为"的降级尝试：静默传坏数据的代价远高于明确拒绝。

**什么情况下必须升主版本**（破坏性，老端会直接不通）：

| 改动 | 是否升版本 |
| --- | --- |
| 帧头布局（type/flags/length） | 是 |
| 握手顺序或消息语义 | 是 |
| 校验算法（SHA-256） | 是 |
| 新增 JSON 字段 | 否 |
| 新增消息类型 | 否 |
| 改块大小 | 否（逐文件协商） |

### 能力协商

握手时双方各带一个 `caps` 数组：

```json
{"t":"hello","v":1,"caps":["sha256","resume","batch","discover","progress"],"name":"Xiaomi 12"}
```

规则：

- 双方取**交集**，只用交集内的能力。
- 未知能力一律忽略（前向兼容）。
- 缺失 `caps` 视为空集，功能降级但连接仍建立。
- 加新能力**不需要**升版本号。

当前能力含义：

| 能力 | 含义 | 缺失时的行为 |
| --- | --- | --- |
| `sha256` | 传输结束后做整文件校验 | 跳过校验，仅凭长度判定成功 |
| `resume` | 支持从字节偏移续传 | 每次从头传 |
| `batch` | 一次会话可连发多个文件 | 单文件会话 |
| `discover` | 支持 UDP 局域网发现 | 只能扫码配对 |
| `progress` | 接收端周期回报进度 | 发送端不显示实时速度 |

### 未知字段

所有控制消息都是 JSON，**必须容忍多余字段**。解析端只读取自己认识的键，
其余原样忽略。这条保证了「加字段不升版本」能够成立。
