
-- Як запустити:
--   docker compose exec db psql -U prorab -d Zavod_database -v ON_ERROR_STOP=1 -f /commands/alternatyvni_scenarii.sql

-- 1ий сценарій: скасування з confirmed (резерв повертається на склад)
BEGIN;

CREATE TEMP TABLE tmp_s1 ON COMMIT DROP AS
SELECT co.customer_order_id AS cus_id, po.production_order_id AS po_id
FROM customer_order co
JOIN schemas s ON s.customer_order_id = co.customer_order_id
JOIN production_order po ON po.schema_id = s.schema_id
WHERE co.status = 'confirmed' AND po.status = 'confirmed'
LIMIT 1;

SELECT m.material_id, m.name, m.available_qty AS before_cancel, pc.reserved_qty
FROM production_order_component pc
JOIN materials m ON m.material_id = pc.material_id
WHERE pc.production_order_id = (SELECT po_id FROM tmp_s1);

-- юзаємо логіку cancelation.sql
WITH co_cancelled AS (
    UPDATE customer_order co
    SET status = 'cancelled'
    WHERE co.customer_order_id = (SELECT cus_id FROM tmp_s1)
      AND co.status IN ('draft', 'confirmed')
      AND NOT EXISTS (
          SELECT 1 FROM production_order po
          JOIN schemas s ON s.schema_id = po.schema_id
          WHERE s.customer_order_id = (SELECT cus_id FROM tmp_s1)
            AND po.status IN ('done', 'in_progress')
      )
    RETURNING customer_order_id
),
po_cancelled AS (
    UPDATE production_order po
    SET status = 'cancelled'
    FROM schemas s, co_cancelled c
    WHERE po.schema_id = s.schema_id
      AND s.customer_order_id = c.customer_order_id
      AND po.status IN ('draft', 'confirmed')
    RETURNING po.production_order_id
),
returned AS (
    SELECT pc.material_id, SUM(pc.reserved_qty) AS qty
    FROM production_order_component pc
    JOIN po_cancelled c ON pc.production_order_id = c.production_order_id
    GROUP BY pc.material_id
)
UPDATE materials m
SET available_qty = available_qty + r.qty
FROM returned r
WHERE m.material_id = r.material_id
RETURNING m.material_id, m.name, m.available_qty AS after_cancel;

-- перевірка на cancelled
SELECT customer_order_id, status FROM customer_order WHERE co.customer_order_id = (SELECT cus_id FROM tmp_s1);
SELECT production_order_id, status FROM production_order WHERE po.production_order_id = (SELECT po_id FROM tmp_s1);

ROLLBACK;


--2ий сценарій: спроба підтвердити замовлення з незаблоканою схемою
BEGIN;

CREATE TEMP TABLE tmp_s2 ON COMMIT DROP AS
WITH ins AS (
    INSERT INTO customer_order (customer_id, product_name, ordered_qty)
    VALUES (1, 'Oak chair', 10)
    RETURNING customer_order_id
)
SELECT customer_order_id AS cus_id FROM ins;

INSERT INTO schemas (customer_order_id, name, is_locked)
SELECT cus_id, 'Unlocked schema', false FROM tmp_s2;

-- юзаємо confirm_customer.sql, має повернути 0 рядків
UPDATE customer_order co
SET status = 'confirmed', accepted_at = now()
WHERE co.customer_order_id = (SELECT cus_id FROM tmp_s2)
  AND co.status = 'draft'
  AND EXISTS (
      SELECT 1 FROM schemas s
      WHERE s.customer_order_id = co.customer_order_id AND s.is_locked
  )
RETURNING co.customer_order_id, co.status;

-- статус лишився draft
SELECT customer_order_id, status FROM customer_order WHERE customer_order_id = :cus_unlocked;

ROLLBACK;


--3ій сценарій: спроба скасувати замовлення після старту (in_progress)
BEGIN;

CREATE TEMP TABLE tmp_s3 ON COMMIT DROP AS
SELECT customer_order_id AS cus_id
FROM customer_order
WHERE status = 'in_progress'
LIMIT 1;

--cancelation.sql не скасовує, повертає 0 рядків
UPDATE customer_order co
SET status = 'cancelled'
WHERE co.customer_order_id = (SELECT cus_id FROM tmp_s3)
  AND co.status IN ('draft', 'confirmed')
  AND NOT EXISTS (
      SELECT 1 FROM production_order po
      JOIN schemas s ON s.schema_id = po.schema_id
      WHERE s.customer_order_id = (SELECT cus_id FROM tmp_s3)
        AND po.status IN ('done', 'in_progress')
  )
RETURNING co.customer_order_id, co.status;

-- статус in_progress так і лишився
SELECT customer_order_id, status FROM customer_order WHERE customer_order_id = (SELECT cus_id FROM tmp_s3);

ROLLBACK;