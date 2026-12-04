# Gemini 4 long decode fixtures

Trimmed from a streamed `gemini-4-carbon` probe on 2026-12-02 (thinking level low, a prompt asking
the model to copy 5,800 numbered lines, `maxOutputTokens` 76,000). Text is shortened, and
continuation tokens, thought signatures, and response ids are replaced with placeholders. Usage
numbers are as returned.

- `streaming_hop1.sse`: two early events, the first two checkpoint events (a continuation token
  and no finish reason, every 5,000 output tokens after the first 32,768), the last checkpoint,
  and the hop-ending event (`CONTINUATION` at 65,536 output tokens, an empty text part carrying
  a thought signature, and a token).
- `streaming_hop2.sse`: hop 2, sent with hop 1's token. Its prompt count is hop 1's prompt plus
  hop 1's output. Resending the same token returned the same text.
- `nonstreaming_hop1.json`, `nonstreaming_hop2.json`: built in the shape of the streamed final
  events and of a non-streaming response from 2026-11-17 (one part with text and a thought
  signature), with Carbon's 32,768-token non-streaming hop size.
