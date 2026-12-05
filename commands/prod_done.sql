BEGIN;

\set ID 101
SELECT 1 FROM production_order WHERE production_order_id = :ID FOR UPDATE;

WITH total AS
(
    SELECT :ID as production_order_id,
           (SELECT SUM(qty) FROM production_record WHERE production_order_id = :ID) as produced,
           (SELECT COUNT(production_record_id) FROM production_record WHERE production_order_id = :ID) as num_prod,
           (SELECT COUNT(inspection_id) FROM inspection WHERE production_order_id = :ID)) as num_insp,
           (SELECT SUM(accepted_qty) FROM inspection WHERE production_order_id = :ID) as accepted,
           (SELECT COALESCE(SUM(qty), 0)
           FROM scrap_record as sr
           LEFT JOIN inspection as i
           ON sr.inspection_id = i.inspection_id
           WHERE i.production_order_id = :ID) as scrapped
),

checking AS
(
    UPDATE production_order as po
    SET status = 'done'
    FROM total as t
    WHERE po.production_order_id = t.production_order_id and
          po.planned_qty = t.produced and
          t.num_prod = t.num_insp and
          po.status = 'in_progress'
    RETURNING po.production_order_id
)

INSERT INTO production_completion(production_order_id, accepted_qty, scrapped_qty)
SELECT c.production_order_id,
       t.accepted,
       t.scrapped
FROM checking as c
LEFT JOIN total as t
ON s.production_order_id = t.production_order_id;


COMMIT;