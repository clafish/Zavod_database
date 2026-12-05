BEGIN;

SELECT 1 FROM customer_order WHERE customer_order_id = 101 FOR UPDATE;

WITH order_info AS
(
SELECT co.customer_order_id,
       co.ordered_qty,
       s.schema_id
FROM customer_order as co
LEFT JOIN schemas as s
ON co.customer_order_id = s.customer_order_id
WHERE co.customer_order_id = 101 and
      co.status = 'confirmed' and
      s.is_locked
ORDER BY s.version_no DESC
LIMIT 1
),

new_id AS (
    SELECT nextval(pg_get_serial_sequence('production_order', 'production_order_id')) AS id
)

INSERT INTO production_order (production_order_id, schema_id, root_order_id, order_num, planned_qty)
OVERRIDING SYSTEM VALUE
SELECT new_id.id,
       oi.schema_id,
       NULL,
       new_id.id::text,
       FROM production_order
       WHERE root_order_id IS NULL)::text,
       oi.ordered_qty
FROM order_info as oi
WHERE NOT EXISTS (
    SELECT 1
    FROM production_order po
    JOIN schemas as s2
    ON s2.schema_id = po.schema_id
    WHERE s2.customer_order_id = oi.customer_order_id
      AND po.root_order_id IS NULL
      AND po.status != 'cancelled'
)

RETURNING production_order_id, order_num, status, planned_qty;
COMMIT;