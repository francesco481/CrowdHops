# Pipeline: specificație pentru agent

## Avem nevoie de el?

**Da, dar mic.** Șase oameni integrează des, iar trei dintre ei nu pot compila aplicația iOS. Pipeline-ul prinde automat codul care nu compilează, criptarea diferită între Swift și Node și cheile urcate din greșeală.

**Limită: 45 de minute de lucru.** Dacă build-ul iOS nu merge în acest timp, păstrăm restul. **Îl face L2**, după task-ul 0.2.

| Job | Rulează pe | Când | Blochează merge? |
|---|---|---|---|
| `secrets` | Ubuntu | Fiecare PR | **Da** |
| `core` | Ubuntu, imaginea Docker `swift` | PR cu schimbări în `core/` sau `docs/vectors/` | **Da** |
| `sim` | Ubuntu, Node 22 | PR cu schimbări în `sim/` sau `docs/vectors/` | **Da** |
| `ai` | Ubuntu | PR cu schimbări în `ai/` | **Da** |
| `ios` | macOS, Xcode 26.2+ | Push pe `main` cu schimbări în `ios/` sau `core/`, sau manual | Nu |

**Nu automatizăm:** TestFlight, semnarea aplicației, instalarea pe telefoane, testele Bluetooth. Simulatorul iOS nu are Bluetooth, deci T0–T13 rămân manuale.

---

## Textul pentru agent

Copiați tot blocul de mai jos.

```text
Creează pipeline-ul CI pentru repo-ul CrowdHops, cu GitHub Actions.

CONTEXT
- Citește întâi PLAN.md, docs/CONTRACT.md și docs/WORKFLOW.md.
- Suntem la un hackathon de 24 de ore. Vrem ceva mic și rapid, nu complet.
- Repo-ul e PRIVAT, deci minutele Actions sunt limitate, iar cele de macOS
  se consumă mult mai repede decât cele de Linux.
- Unele foldere (core/, sim/, ai/, ios/) pot lipsi încă. Un job al cărui
  folder sau manifest lipsește trebuie să fie sărit, nu să eșueze.

LIVRABILE
1. .github/workflows/ci.yml: joburile changes, secrets, core, sim, ai, ci-ok
2. .github/workflows/ios.yml: build-ul iOS, separat
3. .github/pull_request_template.md: lista "Când e gata un task"
   din docs/WORKFLOW.md

CI.YML
- Pornește la pull_request și la push pe main.
- Jobul "changes" detectează folderele modificate. Condiționează joburile cu
  "if" la nivel de job. Nu folosi "paths" la nivel de workflow: un workflow
  care nu pornește lasă verificările obligatorii în așteptare.
- secrets: caută chei în commit-urile din PR cu gitleaks (checkout cu
  fetch-depth: 0). Rulează mereu.
- core: container cu imaginea oficială swift, versiune fixată și compatibilă
  cu swift-tools-version din core/Package.swift; rulează "swift test" în core/.
- sim: Node 22, "npm ci" și "npm test" în sim/.
- ai: detectează limbajul după manifest (package.json sau pyproject.toml /
  requirements.txt) și rulează testele, dacă există.
- ci-ok: rulează mereu, depinde de toate și eșuează dacă vreun job a eșuat
  sau a fost anulat. Un job sărit e acceptat. Este singura verificare
  pe care o cerem la merge.

IOS.YML
- Pornește la push pe main cu schimbări în ios/ sau core/ și manual
  (workflow_dispatch). Nu la fiecare PR.
- Rulează pe macos-26 și alege explicit un Xcode 26.2 sau mai nou.
- Build pentru simulator, fără semnare (CODE_SIGNING_ALLOWED=NO).
- Dacă aplicația are nevoie de Env.swift, generează-l cu valori false,
  evidente. Nu folosi chei reale.
- Cache pentru pachetele Swift. La eșec, arată primele erori în rezumat.
- timeout-minutes: 20.

REGULI
- permissions: contents: read. Nimic în plus fără motiv scris.
- concurrency cu cancel-in-progress pe PR-uri.
- timeout-minutes pe fiecare job; țintă sub 5 minute pentru ci.yml.
- Acțiunile externe sunt fixate la SHA complet, cu versiunea în comentariu.
- Nu cere secrete GitHub, nu publica nimic, nu face deploy.
- Nu modifica PLAN.md, docs/CONTRACT.md sau codul aplicației.

VERIFICARE
- Rulează actionlint pe fișiere.
- Lucrează pe branch-ul l2/ci și deschide un PR. Nu face merge.
- Arată rularea reală din PR. Verifică și că un test stricat intenționat face
  ci-ok roșu, apoi scoate testul stricat.
- La final scrie ce ai verificat, ce nu, și ce trebuie setat manual în GitHub.
```

---

## După ce e gata

1. L2 verifică PR-ul împreună cu L3.
2. Dacă planul GitHub permite, proprietarul repo-ului cere verificarea `ci-ok` înainte de merge. Altfel, rămâne regula din [WORKFLOW.md](WORKFLOW.md).
3. Dacă minutele Actions se termină, M1 compilează local înainte de fiecare tag.
