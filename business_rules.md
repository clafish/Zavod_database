# Правила моделі: виконання виробничого замовлення

## 1. Специфікація

- Під кожне клієнтське замовлення складається своя специфікація (`Schemas` з рядками `SchemaMaterials`).
- Після погодження ставиться `is_locked = true`, і виробниче замовлення створюється лише на заблокованій специфікації.
- Будь-яка зміна це нова версія (`version_no + 1`). Вона діє для нових замовлень, а завершена партія зберігає свою версію.
- Запущене замовлення завершується на своїй специфікації. Якщо зміна потрібна до старту, замовлення скасовується й створюється нове.

## 2. Матеріали й резервування

- `available_qty` це вільний залишок: резервування його зменшує, скасування повертає.
- Потреба = `qty_per_unit × planned_qty`.
- Якщо два замовлення конкурують за матеріал, перше підтверджене отримує його. Друге чекає на блокування, а потім перевіряє залишок заново: якщо матеріалу бракує, воно нічого не резервує й лишається `draft`.
- Резервування виконується одним кроком із блокуванням рядків `materials`, щоб залишок не списали двічі.
- Заміна матеріалів не допускається.

## 3. Споживання

- Під час старту списується весь резерв: один `ConsumptionRecord` на матеріал.
- Перевитрата добирається з `available_qty`, якщо матеріал є.
- Невикористаного матеріалу немає, тому повертати нічого. Повернення резерву можливе лише при скасуванні до старту.

## 4. Випуск і контроль

- Оператори записують випуск у `ProductionRecord`, поки сума не дорівнює `planned_qty`.
- Інспектор перевіряє всю продукцію: прийнято + брак = вироблено.
- Відхилена продукція йде у брак, доопрацювання немає. Кожен брак має причину в `ScrapRecord`.

## 5. Закриття

- `ProductionCompletion` є знімком (прийнято, брак, час, примітка) і після закриття не змінюється.
- Клієнтське замовлення стає `done`, коли прийнята кількість дорівнює `ordered_qty`.
- Нерозв'язаний залишок = `ordered_qty` − прийнята кількість.

## 6. Статуси

| Об'єкт | Дозволені переходи |
| --- | --- |
| Клієнтське замовлення | draft → confirmed → in_progress → done; draft або confirmed → cancelled |
| Виробниче замовлення | draft → confirmed → in_progress → done; draft або confirmed → cancelled |

Після старту скасувати не можна, бо матеріал уже списано. Клієнтське замовлення стає `in_progress`, коли стартує виробниче замовлення.

## 7. Одиниці

Усі кількості цілі. Кожен матеріал веде в одній одиниці з `pcs`, `mm`, `g`, тому дробових значень немає.


## 8. Записане й похідне

| Записано | Похідне |
| --- | --- |
| Резерви, списання, випуск, перевірки, брак, рядки специфікації | Планова потреба = `qty_per_unit × planned_qty` |
| Підсумок закриття (знімок) | Фактична витрата = сума списань; перевитрата = витрата − резерв |
|  | Відхилено = сума `ScrapRecord.qty` |
|  | Нерозв'язаний залишок (див. п. 5) |

## 9. Спрощення

Один цех. Координатор окремою сутністю не моделюється. Надходження на склад не ведеться, а `available_qty` оновлює процес.

## 10. Перевірка бізнес-правил у базі даних

| № | Бізнес-правило | Механізм забезпечення в БД | Запит для перевірки | Результат перевірки |
| --- | --- | --- | --- | --- |
| 1 | Невід’ємний залишок матеріалів та точне резервування: `available_qty >= 0`; при переході замовлення з `draft` у `confirmed` резервується `qty_perunit × planned_qty` із блокуванням рядків (`FOR UPDATE`). | `CHECK (available_qty >= 0)` у таблиці `materials`; атомарне оновлення з блокуванням рядків під час резервування. | UPDATE materials SET available_qty = available_qty - 100000 WHERE name = 'Oak board'; | Пройдено. Спроба списати більше наявного залишку блокується обмеженням цілісності (SQLSTATE 23514). |
| 2 | Списання лише зарезервованих матеріалів: запис у `consumption_record` дозволений тільки для матеріалу, попередньо зарезервованого під відповідне `production_order`. | Складений зовнішній ключ `FOREIGN KEY (production_order_id, material_id)` на `production_order_component(production_order_id, material_id)`. |INSERT INTO consumption_record (production_order_id, material_id, operator_id, qty) SELECT po.production_order_id, m.material_id, o.operator_id, 1 FROM production_order po CROSS JOIN materials m CROSS JOIN operators o WHERE po.order_num = '1' AND m.name = 'Pine board' AND o.name = 'Operator 01';| Пройдено. Спроба списати незарезервований під замовлення матеріал блокується (SQLSTATE 23503). |
| 3 | Узгодженість статусів та часових міток: `draft` не може мати заповненого `confirmed_at` / `accepted_at`, а підтверджені та активні замовлення зобов’язані мати відповідну дату. | Табличні обмеження `chk_accepted_at` (`customer_order`) та `chk_confirmed_at` (`production_order`). | 1) INSERT INTO customer_order (customer_id, product_name, ordered_qty, accepted_at, status) VALUES (7600, 'Rule check', 1, now(), 'draft'); 2) INSERT INTO customer_order (customer_id, product_name, ordered_qty, accepted_at, status) VALUES ((SELECT min(customer_id) FROM customers), 'Pupupu', 1, NULL, 'confirmed'); 3) UPDATE production_order SET status = 'confirmed' WHERE order_num = '9744'; 4) INSERT INTO customer_order (customer_id, product_name, ordered_qty, accepted_at, status) VALUES (7600, 'Rule check', 1, now(), 'shipped'); | Пройдено. Будь-яка невідповідність між статусом і часовою міткою відхиляється (SQLSTATE 23514). |
| 4 | Унікальність номерів та єдиний підсумок закриття: одне виробниче замовлення має унікальний `order_num` і не більше одного запису в `production_completion`. | `UNIQUE` на `production_order(order_num)` та `PRIMARY KEY (production_order_id)` у `production_completion`. | 1) INSERT INTO production_order (schema_id, order_num, planned_qty) SELECT schema_id, order_num, 1 FROM production_order WHERE order_num = '1'; 2) INSERT INTO production_completion (production_order_id, accepted_qty, scrapped_qty) SELECT production_order_id, 1, 0 FROM production_order WHERE order_num = '1'; | Пройдено. Повторна вставка підсумку або дублювання номера замовлення відхиляється (SQLSTATE 23505). |
| 5 | Контроль кількостей при закритті замовлення (`in_progress → done`): закриття дозволене лише коли `SUM(production_record.qty) = planned_qty` та `SUM(inspection.accepted_qty) + SUM(scrap_record.qty) = SUM(production_record.qty)`. | Транзакційний запит закриття з блокуванням `FOR UPDATE` та перевіркою агрегованих сум перед оновленням статусу і вставкою в `production_completion`. | Не виконується  перехід у статус `done` (`UPDATE 0`) і не створив запис у `production_completion`, залишивши замовлення в статусі `in_progress`. Для коректно укомплектованих замовлень, де всі кількості збігаються, закриття виконується атомарно з фіксацією підсумку в `production_completion`. |
| 6 | Допустимі одиниці виміру матеріалів. | `CHECK` на колонці `unit` у таблиці `materials` (`materials_unit_check`). | `INSERT INTO materials (name, unit, available_qty) VALUES ('Rope', 'm', 5);` | Пройдено. Недопустима одиниця виміру відхиляється (SQLSTATE 23514). |
