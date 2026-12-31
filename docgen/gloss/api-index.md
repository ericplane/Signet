# Using the API Reference

Use these pages to look up a function, a codec or a type. To send your first event, start with [Getting Started](../getting-started.md). To pick the right feature for a job, read the [guide in order](../guide.md).

## Which API page do I need?

| Page | What you will find |
| --- | --- |
<!-- gloss:api-pages -->
| [Types](types.md) | Option tables, return shapes and the named types signatures use. |

Each larger API page begins with a member index. A **server** or **client** badge tells you where to call a member; a **yields** badge means the calling thread may wait before it returns.

## Reading a signature

`player: Player` means you pass a Player object. A `?`, as in `timeout: number?`, means the value is optional. A tuple such as `(boolean, WaitReadyFailure?)` means there are several return values: here, a boolean followed by an optional reason.

## Generated reference

- [Types and byte costs](../reference/types-and-byte-costs.md): every `t.*` codec, its bytes and its checks.
- [Limits and defaults](../reference/limits-and-defaults.md): every knob, its default and why.
- [My event never arrives](../reference/my-event-never-arrives.md): every silent drop, where it happens and the fix.

The signatures and descriptions are generated from the library source. The documentation version should match the Signet version you have installed.
