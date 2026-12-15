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
