# Запуск бази даних

База запускається в Docker разом із pgAdmin. Під час першого запуску схема, тестові дані та історія виробництва завантажуються автоматично.

## Доступи

| Що | Значення |
|---|---|
| **pgAdmin (у браузері)** | http://localhost:55050 |
| pgAdmin — логін | `123@course.local` |
| pgAdmin — пароль | `korzhtop` |
| **PostgreSQL** — хост | `localhost` (з комп'ютера) / `db` (з pgAdmin, всередині Docker) |
| PostgreSQL — порт | `55432` (з комп'ютера) / `5432` (всередині Docker) |
| PostgreSQL — база | `Zavod_database` |
| PostgreSQL — користувач | `prorab` |
| PostgreSQL — пароль | `korzhtop` |
| Версія PostgreSQL | 18.6 |

Ці значення задані в `compose.yaml`. Пароль і порти можна змінити через файл `.env` поруч із `compose.yaml` (змінні `POSTGRES_PASSWORD`, `POSTGRES_PORT`, `PGADMIN_PORT`, `PGADMIN_DEFAULT_EMAIL`, `PGADMIN_DEFAULT_PASSWORD`).

## 1. Запуск

Потрібен запущений Docker Desktop. У папці репозиторію:

```bash
docker compose up -d --wait
```

Під час **першого** запуску база сама виконує три скрипти, по черзі:

1. `schema.sql` — таблиці й обмеження;
2. `data/data.sql` — клієнти, оператори, інспектори, матеріали, 500 замовлень і схем;
3. `data/production_data.sql` — історія виробництва (~7 500 клієнтських і ~10 000 виробничих замовлень).

Це займає кілька секунд. Команда завершиться, коли база вже заповнена й готова.

## 2. Вхід у pgAdmin

1. Відкрий http://localhost:55050.
2. Увійди: `123@course.local` / `korzhtop`.
3. Зліва: **Servers → Databases → P1-SUN manudacturing**.
4. При першому підключенні pgAdmin попросить пароль бази: `korzhtop`. Можна поставити галочку **Save password**.
5. Таблиці: **Databases → Zavod_database → Schemas → public → Tables**.

## 3. Перевірка, що дані на місці

```bash
docker compose exec db psql -U prorab -d Zavod_database -c '\dt'
```

Має бути 14 таблиць. Кількість рядків:

```bash
docker compose exec db psql -U prorab -d Zavod_database -c "SELECT (SELECT count(*) FROM customer_order) AS customer_orders, (SELECT count(*) FROM production_order) AS production_orders;"
```

## 4. Запуск запитів процесу (`commands/`)

Папка `commands` доступна всередині контейнера як `/commands`. Файл запускається так:

```bash
docker compose exec db psql -U prorab -d Zavod_database -v ON_ERROR_STOP=1 -f /commands/create_cus_order.sql
```

Порядок процесу та опис кожного файлу — у `QUERIES.md`:

```
create_cus_order → create_schema → confirm_customer → create_production_order
→ confirm_production_and_reserve → launch_prod → produce → inspection → prod_done
→ create_extra → … → close_customer          (cancelation — окремо)
```

Важливо:
- **ID у файлах.** Частина файлів має ID прямо в коді (`101`, `42`), частина — у `\set` на початку. Перед запуском заміни їх на ID свого замовлення (новий ID показує `RETURNING` попереднього кроку).
- **Тільки через psql.** Файли з `\set` (`produce`, `inspection`, `prod_done`, `create_extra`, `close_customer`, `cancelation`) — це команди psql, вони не працюють у Query Tool pgAdmin. Запускай їх командою вище. Файли без `\set` можна виконувати і в pgAdmin.

Інтерактивна консоль psql (вихід — `\q`):

```bash
docker compose exec db psql -U prorab -d Zavod_database
```

## 5. Скинути все й завантажити дані заново

Скрипти з кроку 1 виконуються **тільки коли база порожня**. Якщо контейнер уже запускали раніше (навіть з іншою схемою), нові файли не підхопляться, а pgAdmin не імпортує список серверів. Тоді видали томи й запусти знову:

```bash
docker compose down -v
docker compose up -d --wait
```

`-v` видаляє всі дані бази й налаштування pgAdmin. Після запуску все створиться заново зі скриптів.

## 6. Зупинка

| Команда | Контейнери | Дані |
|---|---|---|
| `docker compose stop` | зупиняються | лишаються |
| `docker compose down` | видаляються | лишаються |
| `docker compose down -v` | видаляються | **видаляються** |

Після `stop` або `down` наступний `docker compose up -d --wait` підніме базу з тими самими даними.

## Якщо щось не працює

- **`failed to connect to the docker API ... docker.sock`** — Docker Desktop не запущений. Запусти його і зачекай, поки з'явиться *Engine running*.
- **`port is already allocated`** — порт 55432 або 55050 зайнятий. Створи `.env` з іншим портом, напр. `POSTGRES_PORT=55433`.
- **Таблиць немає або вони старі** — том лишився з попереднього запуску, див. крок 5.
- **У pgAdmin порожній список серверів** — те саме, крок 5.
- **Windows PowerShell** не підтримує `< файл`. Використовуй варіант з `-f /commands/...` з кроку 4.
