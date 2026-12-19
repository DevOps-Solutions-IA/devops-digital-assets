# Retained attempts
- 001: synthetic fixture violated active review requirement; original PostgreSQL error preserved under target/u03a-attempt-001. Added valid synthetic reviews; no trigger disabled.
- 002: database checks passed.
- 003: SQL passed; Playwright wrapper rejected unsupported screenshot option. Original logs preserved.
- 004: U01 7/7 and U02 6/6 passed; U03A 2/3, logout assertion raced actual navigation. Added wait for completed logout and replay of original cookie; original private artifacts retained.
- 005: U01 7/7, U02 6/6, U03A 3/3 plus actual PG outage 1/1; DB PASS.
- 006: expanded pagination and outage checks; U03A 3/3 + actual outage 1/1; DB PASS. Application unchanged since 005; added Rust cfg(test) cases after browser run; release build and Rust tests passed.
- Initial offline build default cache lacked postgres package; admitted existing cache used, no dependency change.
Raw outputs stay local under target. Published extracts omit runtime private records. Synthetic snapshots are not real lifecycle acceptance.
