# opencode fixtures

Message lists in the shape opencode 1.x keeps in `session_message` (its type,
and its JSON body), the newest first, as `OpencodeState.query` returns them.
The bodies follow what opencode 1.19.6 writes — `time.created` and
`time.completed` in milliseconds, `finish`, tool parts with `state.status`, an
`idle` message with its `outcome` at the end of a run — with invented content.
`expected.json` names the state `OpencodeState.reading` must give each one at
its `now`; `null` is no reading at all. Read by `SessionAgentSuite`.
