BEGIN;

\set accepted 1
\set inspector 1
\set production_orderID 101
\set 'NOTE' 'hyinya peredelivay blya'

SELECT 1 FROM production_order WHERE production_order_id = :production_orderID FOR UPDATE;

WITH inspect AS
(
    INSERT INTO inspection (production_order_id, inspector_id, accepted_qty)
    SELECT po.production_order_id,
           :inspector,
           :accepted
    FROM production_order as po
    WHERE po.production_order_id = :production_orderID and
          po.status = 'in_progress' and
          (SELECT COALESCE(SUM(accepted_qty), 0)
          FROM inspection
          WHERE production_order_id = :production_orderID)
          +
          (SELECT COALESCE(SUM(qty), 0)
          FROM scrap_record as sr
          LEFT JOIN inspection as i
          ON sr.inspection_id = i.inspection_id
          WHERE i.production_order_id = :production_orderID)
          +
          :accepted <=(SELECT SUM(qty) FROM production_record WHERE production_order_id = :production_orderID) and
          (SELECT COUNT(production_record_id) FROM production_record WHERE production_order_id = :production_orderID) >
          (SELECT COUNT(inspection_id) FROM inspection WHERE production_order_id = :production_orderID)
          RETURNING production_order_id, inspection_id, accepted_qty
)

INSERT INTO scrap_record (inspection_id, reason, qty)
SELECT inspect.inspection_id,
       :'NOTE',
       s.scrap
FROM inspect (SELECT inspect.inspection_id,
                 (SELECT qty FROM production_record
                  WHERE production_order_id = :production_orderID
                  ORDER BY recorded_at DESC LIMIT 1) - inspect.accepted_qty AS scrap
                  FROM inspect) AS s
WHERE s.scrap > 0;

COMMIT;