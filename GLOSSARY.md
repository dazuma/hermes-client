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

### Sessions

**Session**:
A conversation record stored on the gateway: a transcript, usage counters and
metadata, identified by its session id. Every turn lands in exactly one
session, whichever surface sent it.
_Avoid_: thread, chat, history

**Transcript**:
The ordered messages a session has stored, which surfaces that continue the
session load as a turn's context.
_Avoid_: history, messages (on their own)

**Session key**:
A caller-chosen name that selects or binds a session and scopes the agent's
long-term memory. Kept apart from the **session id**, which identifies the
session itself.
_Avoid_: conversation id, channel id

**Source**:
The channel that created a session: the API server, the CLI, a scheduled job
or a messaging platform. The API can only continue sessions it created.
_Avoid_: origin, platform

**Fork**:
To start a new session from a copy of another's transcript. The new session
records the original as its **parent session**, and the original ends.
_Avoid_: branch, clone, copy

**Parent session**:
The session another session was started from, such as the original of a fork.

**Ended**:
The state of a session that has been closed, by a fork or by the caller, with
an end reason.
_Avoid_: closed, archived (a separate display flag)

**Conversation**:
A chain of Responses turns, each continuing from the previous response,
tracked by the latest response id or by a server-kept name. Its context comes
from the stored responses, not from a session's transcript, so it is not a
session.
_Avoid_: session (for a conversation), thread

### Agent setup

**Skill**:
A named capability package the agent can load on demand.

**Toolset**:
A named group of tools that is switched on or off for a platform.

**Provider**:
An upstream LLM service the gateway can route a turn to.
_Avoid_: backend, vendor

**Model route**:
The name a caller passes to pick the model for a turn: the agent's own id or
a configured alias for a provider's model. Kept apart from an **upstream model
id**, the provider's own name for one of its models.
_Avoid_: model (on its own, when the two could be confused)

### Turns

**Turn**:
One user message and all the agent's work to answer it: model calls, tool
calls and the final reply.
_Avoid_: exchange, round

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
