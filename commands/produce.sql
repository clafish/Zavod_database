BEGIN;
\set qty 2

SELECT 1 FROM production_order WHERE production_order_id = 101 FOR UPDATE;

INSERT INTO production_record (production_order_id, operator_id, qty)
SELECT po.production_order_id,
       1,
       :qty -- amount of produced at those moment
FROM production_order as po
WHERE po.production_order_id = 101
      AND po.status = 'in_progress'
      AND (SELECT COALESCE(SUM(qty), 0)
      FROM production_record as pr
      WHERE pr.production_order_id = po.production_order_id) + :qty <= po.planned_qty;

COMMIT;