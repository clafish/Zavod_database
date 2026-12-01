BEGIN;

SELECT 1 FROM customer_order WHERE customer_order_id = 101 FOR UPDATE;
LOCK TABLE production_order IN SHARE ROW EXCLUSIVE MODE;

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
)

INSERT INTO production_order (schema_id, root_order_id, order_num, planned_qty)
SELECT oi.schema_id,
       NULL,
       (SELECT coalesce(max(order_num::int), 100) + 1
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