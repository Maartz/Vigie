# Contributing to Vigie

Thanks for wanting to help. Bug reports, fixes and small improvements are welcome; for
anything larger, open an issue first, so that we agree on it before you spend time.

## Running it

"Try it locally" in the [README](README.md) starts Vigie with its demo. The tests run
against the development database server:

```sh
ROOST_ENV=test swift test --no-parallel
```

A change comes with its tests. No test reaches the network: outgoing requests go
through `Outbound.transport`, which tests replace with a `RecordingTransport`.

## Sending a change

- One change per pull request, with a description that says what it changes for the
  people who use Vigie.
- Sign off each commit (`git commit -s`), which adds a `Signed-off-by:` line. It
  certifies that you wrote the change or have the right to submit it under Vigie's
  license, as the [Developer Certificate of Origin](https://developercertificate.org)
  describes.
- By contributing, you agree that your change is licensed under the
  [AGPL-3.0-or-later](LICENSE), like the rest of Vigie.

## Writing

Pages, mails and texts speak plainly to the person using them, in sentence case, and
name things by what people control, not by how Vigie is built.
