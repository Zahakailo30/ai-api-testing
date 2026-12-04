# ai-api-testing

API-регресія для публічного [Swagger Petstore v3](https://petstore3.swagger.io/)
(`https://petstore3.swagger.io/api/v3`, специфікація: [openapi.json](https://petstore3.swagger.io/api/v3/openapi.json)).

## Що всередині

```
collections/petstore-collection.json   Postman-колекція (v2.1)
results/                               машинні результати прогонів (JUnit XML), не комітяться
reports/                               HTML-звіти, не комітяться
```

Колекція перевіряє повний життєвий цикл тварини (`/pet`):

| # | Запит | Очікуваний статус (за OpenAPI) |
|---|-------|--------------------------------|
| 1 | `POST /pet`: створити | 200 Successful operation |
| 2 | `GET /pet/{petId}`: отримати | 200 Successful operation |
| 3 | `PUT /pet`: оновити | 200 Successful operation |
| 4 | `GET /pet/{petId}`: перевірити оновлення | 200 Successful operation |
| 5 | `DELETE /pet/{petId}`: видалити | 200 Pet deleted |
| 6 | `GET /pet/{petId}`: перевірити видалення | 404 Pet not found |

Що перевіряє кожен запит:
- **статус** відповідає документації;
- **схема**: тіло відповіді валідується JSON Schema, побудованою з `components.schemas.Pet` (`Category`, `Tag`, enum `status`);
- **узгодженість даних**: `id`, `name`, `status`, `category`, `photoUrls`, `tags` збігаються з тим, що відправили (після оновлення збігаються з новими даними, і зміни реально застосовані);
- час відповіді менший за 5 с (перевірка на рівні колекції).

**Тестові дані.** Фіксованих даних немає. Pre-request запиту «Create pet» генерує унікальний `petId`
(timestamp + випадкові цифри) і випадкові name/category/tags/status.

**Прибирання.** Запит 5 видаляє створену тварину. Якщо запит 6 бачить, що вона досі існує, він видаляє її ще раз.
Наприкінці прогону колекція очищає свої тимчасові змінні.

`baseUrl` задано змінною колекції. Щоб запустити проти іншого середовища, перевизначте її через `--env-var`.

## Як запустити

Потрібен Node.js 18+.

```bash
npm install -g newman newman-reporter-htmlextra

newman run collections/petstore-collection.json \
  --reporters cli,junit,htmlextra \
  --reporter-junit-export results/junit.xml \
  --reporter-htmlextra-export reports/report.html
```

PowerShell (список репортерів обов'язково в лапках, інакше PowerShell розіб'є його на масив):

```powershell
newman run collections/petstore-collection.json --reporters "cli,junit,htmlextra" --reporter-junit-export results/junit.xml --reporter-htmlextra-export reports/report.html
```

Попередження `DeprecationWarning: fs.F_OK is deprecated` на Node 24 походить від самого newman і на результат не впливає.

Інший сервер:

```bash
newman run collections/petstore-collection.json --env-var "baseUrl=http://localhost:8080/api/v3"
```

У Postman: **Import** → `collections/petstore-collection.json` → **Run collection**.
Запити залежать один від одного, тому запускайте всю колекцію по порядку, а не окремі запити.

## CI: GitHub Actions

Workflow `.github/workflows/newman.yml` (**API regression (Newman)**):

### Коли запускається

| Подія | Перевірка Jira | Регресія |
|-------|----------------|----------|
| push у `main`, якщо змінились `collections/**`, `scripts/jira-gate.sh` або сам workflow | ні | завжди |
| вручну: **Actions → API regression (Newman) → Run workflow** | ні | завжди |
| вручну з прапорцем **jira_gate** | так | лише якщо є тікети |
| за розкладом: щопонеділка о 07:00 UTC (`0 7 * * 1`) | так | лише якщо є тікети |

### Jira gate

Job `jira-gate` (скрипт `scripts/jira-gate.sh`) запускається перед регресією лише для розкладу та ручного запуску з `jira_gate`:

1. Якщо секрету `JIRA_EMAIL` або `JIRA_API_TOKEN` немає, job падає з явною помилкою. Запуск за розкладом
   без секретів стає червоним, а не пропускається мовчки.
2. Вхід перевіряється через `GET /rest/api/3/myself`: потрібні HTTP 200, `accountId`, `accountType = atlassian`,
   `active = true` і, якщо Jira його повертає, email, що збігається з `JIRA_EMAIL`. Без цієї перевірки неправильний
   вхід виглядав би як успіх: Jira може відповісти на пошук анонімно (200 і 0 тікетів).
3. Тікети шукаються через `GET /rest/api/3/search/jql` (усі сторінки) за JQL:
   ```
   project = KAN AND labels = "api-testing" AND status = "Ready for QA" ORDER BY key ASC
   ```
   Лейбл і статус написані так, як вони є в Jira-проєкті KAN (статус `Ready for QA`, id 10005).
   Сайт і JQL задано в `env` workflow (`JIRA_BASE_URL`, `JIRA_JQL`).
4. Знайдені тікети з посиланнями записуються в summary запуску. Якщо тікетів немає, регресія пропускається
   (запуск зелений, у summary написано чому).

### Секрети

**Settings → Secrets and variables → Actions → Repository secrets**, або з терміналу:

```bash
gh secret set JIRA_EMAIL --repo Zahakailo30/ai-api-testing
gh secret set JIRA_API_TOKEN --repo Zahakailo30/ai-api-testing
```

`gh` попросить вставити значення, тож воно не потрапить в історію команд.

- `JIRA_EMAIL`: email Atlassian-акаунта, якому належить токен. Цей акаунт має бачити проєкт KAN.
- `JIRA_API_TOKEN`: API-токен цього акаунта: <https://id.atlassian.com/manage-profile/security/api-tokens> → **Create API token**
  (звичайний токен, не «with scopes»: токени зі скоупами працюють лише через `api.atlassian.com`).

### Звіти

- **Що робить регресія:** Node 20, `newman@6` + `newman-reporter-htmlextra`, репортери `cli`, `json`, `htmlextra`.
- **Артефакти прогону** (зберігаються 30 днів, завантажуються навіть коли assertions падають):
  - `newman-report-json-<номер прогону>`: `newman-report.json`;
  - `newman-report-html-<номер прогону>`: `index.html`.
- **GitHub Pages:** на `main` окремий job `publish-report` публікує HTML-звіт через `actions/deploy-pages`.
  Він працює лише тоді, коли Newman справді відпрацював (крок виконався й записав обидва звіти), зокрема коли
  assertions падають. Якщо регресію пропущено gate'ом або Newman не запустився, на Pages лишається попередній звіт.
  Останній звіт: <https://zahakailo30.github.io/ai-api-testing/>

Job `Run Petstore collection` стає червоним, якщо хоч одна перевірка впала, тому падіння видно у списку прогонів,
а звіт однаково публікується.

Pages має бути увімкнено в **Settings → Pages → Build and deployment → Source: GitHub Actions**.

### Обмеження розкладу GitHub

- Розклад працює лише з дефолтної гілки (`main`); у години пік GitHub може запустити його із запізненням.
- У публічних репозиторіях GitHub вимикає scheduled workflows після 60 днів без активності в репозиторії.
  Тоді увімкніть workflow знову на вкладці **Actions**.

## Примітки

- Petstore — публічна демо-інсталяція: її стан спільний і час від часу скидається, можливі поодинокі збої з боку сервера.
- Звіти та результати лежать у `results/` і `reports/` і в git не потрапляють (див. `.gitignore`).
