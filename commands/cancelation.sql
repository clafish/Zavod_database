BEGIN;

\set cusID 101

SELECT 1
FROM customer_order
WHERE customer_order_id = :cusID
FOR UPDATE;

SELECT m.material_id
FROM materials m
JOIN production_order_component pc ON pc.material_id = m.material_id
JOIN production_order po           ON po.production_order_id = pc.production_order_id
JOIN schemas s                     ON s.schema_id = po.schema_id
WHERE s.customer_order_id = :cusID
  AND po.status = 'confirmed'
ORDER BY m.material_id
FOR UPDATE OF m;

WITH co_cancelled AS (
    UPDATE customer_order as co
    SET status = 'cancelled'
    WHERE co.customer_order_id = :cusID and co.status in ('draft', 'confirmed')
          and NOT EXISTS (SELECT
                          FROM production_order as po
                          LEFT JOIN schemas as s
                          ON s.schema_id = po.schema_id
                          WHERE s.customer_order_id = :cusID and po.status in ('done', 'in_progress'))
    RETURNING customer_order_id
),

po_cancelled AS (
    UPDATE production_order as po
    SET status = 'cancelled'
    FROM schemas as s, co_cancelled as c
    WHERE po.schema_id = s.schema_id
          and s.customer_order_id = c.customer_order_id
          and po.status in ('draft', 'confirmed')
RETURNING po.production_order_id
),

returned AS (
    SELECT material_id,
           SUM(reserved_qty) as qty
    FROM production_order_component as pc
    JOIN po_cancelled as c
    ON pc.production_order_id = c.production_order_id
    GROUP BY material_id
)

UPDATE materials as m
SET available_qty = available_qty + r.qty
FROM returned as r
WHERE r.material_id = m.material_id
RETURNING m.material_id, m.available_qty;

COMMIT;