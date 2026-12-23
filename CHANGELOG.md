# Release History

### v0.3.0 / 2026-12-23

* ADDED: Add transcript cursors, tool previews, and single-message reads
* ADDED: Add readers for the Hermes v1.0 entity fields
* DOCS: Document Hermes v1.0 turn behavior

### v0.2.0 / 2026-12-21

Numerous updates to bring the client in line with hermes 0.23.

* ADDED: Add ConflictError and APIError#code, and map 413 to BadRequestError
* ADDED: Add Hermes v0.23 health and capabilities readers
* ADDED: Update jobs for Hermes v0.23
* ADDED: Retry requests automatically on 429, 503, and safe transport failures
* ADDED: Add request params, session_key, and full idempotency coverage for Hermes v0.23
* ADDED: Update runs entities for Hermes v0.23 and resume run event streams
* ADDED: Add the run control API for Hermes v0.23
* ADDED: Surface chat approval requests and stream status notices for Hermes v0.23
* ADDED: Surface chat outcomes, reasoning, and Responses reasoning details for Hermes v0.23
* ADDED: Add the name_key option to Stream
* ADDED: Add the generic Page for server-paged lists
* ADDED: Add skills, toolsets, and model_catalog resources
* ADDED: Add the sessions resource with CRUD and list
* ADDED: Add sessions transcript and fork
* ADDED: Add sync session chat (sessions.chat)
* ADDED: Add streaming session chat (sessions.stream_chat)
* FIXED: Give each stream its own HTTP connection
* DOCS: Updated readme

### v0.1.0 / 2026-05-26

Initial release (alpha quality)
