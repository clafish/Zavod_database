BEGIN;

\set ID 101

SELECT 1 FROM production_order
WHERE production_order_id = (SELECT COALESCE(root_order_id, production_order_id)
                             FROM production_order WHERE production_order_id = :ID)
FOR UPDATE;

WITH root_id as
(
    SELECT COALESCE(root_order_id, production_order_id) as id
    FROM production_order
    WHERE production_order_id = :ID
),

produced as
(
    SELECT COALESCE(SUM(accepted_qty), 0) as accepted_qty
    FROM production_completion as pc
    LEFT JOIN production_order as po
    ON pc.production_order_id = po.production_order_id, root_id
    WHERE po.production_order_id = root_id.id or po.root_order_id = root_id.id
),

checking as
(
    SELECT COUNT(status) as cou
    FROM production_order, root_id as ro
    WHERE (root_order_id = ro.id or production_order_id = ro.id) and status != 'done' and status != 'cancelled'
),

root_qty as
(
    SELECT ordered_qty,
           status
    FROM customer_order
    WHERE customer_order_id = (SELECT customer_order_id
    FROM schemas as s
    LEFT JOIN production_order as po
    ON s.schema_id = po.schema_id
    WHERE production_order_id = :ID)
)

INSERT INTO production_order (schema_id, root_order_id, order_num, planned_qty)
SELECT po.schema_id,
       production_order_id,
       root_id.id::text || '_' || (1 + (SELECT COUNT(root_order_id) FROM production_order WHERE root_order_id = root_id.id))::text,
       root_qty.ordered_qty - p.accepted_qty
FROM production_order as po, checking, produced as p, root_qty, root_id
WHERE  po.production_order_id = root_id.id and
      checking.cou = 0 and
      root_qty.ordered_qty - p.accepted_qty > 0 and
      root_qty.status = 'in_progress';

COMMIT;