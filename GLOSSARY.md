# Hermes client

The Ruby client for the Hermes Agent API server: chat, Responses, runs, and
scheduled jobs on a Hermes gateway.

## Language

### Runs

**Run**:
One asynchronous agent turn submitted to the gateway, tracked by its run id
until it reaches a terminal status.

**Prompt**:
A question a live run has parked on the caller and is waiting for an answer
to. It is either an **approval** (allow a gated dangerous command) or a
**clarify** (answer the agent's question).
_Avoid_: control, pending control, request (the wire's `request_id` names a
prompt id)

**Execution generation**:
The counter that identifies one execution attempt of a run's admission. An
answer or resolution counts only for the generation the caller observed.
_Avoid_: generation number, epoch

### Turns

**Outcome**:
Whether an agent turn finished cleanly, finished with only part of its
result, or failed. A turn that did not finish cleanly may still carry usable
text.
_Avoid_: status (used for lifecycle state), result

**Commentary**:
Assistant text emitted partway through a turn that is not part of the turn's
final answer.
_Avoid_: interim message, narration

**Reasoning**:
The model's thinking for a turn, surfaced alongside the answer but never part
of it.
_Avoid_: thoughts, chain of thought
