# Operación en Kali
cd /home/wundah/devops-digital-assets
git status --short; git branch --show-current; git rev-parse HEAD
python3 scripts/phasectl.py status
python3 scripts/phasectl.py plan F01
python3 scripts/verify_governance.py
python3 -m unittest discover -s tests -v
cargo fmt --check; cargo test --locked --offline; cargo clippy --locked --offline --all-targets -- -D warnings
No git push, gh, provider API, cloud ni claves reales en etapa LOCAL_ONLY. La apertura/cierre es una decisión de supervisión con checkpoint y evidencia; phasectl solo informa y valida el próximo paso. Para F01 seleccionar contrato abierto, ADR y prueba negativa; registrar evidencia sin editar archivos previos. Para F02 verificar cierre F01 y seguir prompts/F02.md. Pruebas PostgreSQL solo cluster aislado bajo directorio del proyecto, sin tocar cluster del host. No iniciar servidores persistentes sin necesidad.
