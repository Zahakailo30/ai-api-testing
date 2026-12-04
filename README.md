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

- **Коли запускається:** на push у `main`, якщо змінилась колекція (`collections/**`) або сам workflow,
  і вручну: **Actions → API regression (Newman) → Run workflow**.
- **Що робить:** Node 20, `newman@6` + `newman-reporter-htmlextra`, репортери `cli`, `json`, `htmlextra`.
- **Артефакти прогону** (зберігаються 30 днів, завантажуються навіть коли assertions падають):
  - `newman-report-json-<номер прогону>`: `newman-report.json`;
  - `newman-report-html-<номер прогону>`: `index.html`.
- **GitHub Pages:** для прогонів на `main` окремий job `publish-report` публікує HTML-звіт через
  `actions/deploy-pages`, теж навіть коли assertions падають. Останній звіт:
  <https://zahakailo30.github.io/ai-api-testing/>

Job `Run Petstore collection` стає червоним, якщо хоч одна перевірка впала, тому падіння видно у списку прогонів,
а звіт однаково публікується.

Pages має бути увімкнено в **Settings → Pages → Build and deployment → Source: GitHub Actions**.

## Примітки

- Petstore — публічна демо-інсталяція: її стан спільний і час від часу скидається, можливі поодинокі збої з боку сервера.
- Звіти та результати лежать у `results/` і `reports/` і в git не потрапляють (див. `.gitignore`).
