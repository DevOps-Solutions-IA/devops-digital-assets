# Resume — any agent
Read AGENTS.md, then execute projectctl verify and resume. Use returned active checkpoint, contract states, blockers and next action, not chat recall. Preserve all existing evidence. Stop on drift. Do not open F02 or move real funds. No push. Use phase prompt and AGENT-HANDOFF.

## D006 — publicación controlada autorizada por el propietario (2026-12-17)
LOCAL_ONLY continúa para ejecución y pruebas. La única excepción de escritura remota es publicar mediante fast-forward/no-force el candidato local validado, con código y evidencias sanitizados, en la rama indicada por governance/PROJECT.json publication.ref. Esta excepción prevalece sobre prohibiciones previas de push solo para esa rama y por el integrador. No autoriza merge a main, cambios de visibilidad, despliegue, fondos reales, F02 ni certificación independiente. Verificar memoria, build, pruebas y escaneo de historial antes de publicar, y comparar SHA remoto tras el push.
