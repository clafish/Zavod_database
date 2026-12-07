
-- Як запустить:
--   docker compose exec db psql -U prorab -d Zavod_database -v ON_ERROR_STOP=1 -f /commands/indexes.sql
-- =====================================================================

DROP INDEX IF EXISTS idx_production_order_status;
DROP INDEX IF EXISTS idx_production_order_schema_id;
ANALYZE production_order;

-- Без індексів

--перший(без індексів): materials_info
EXPLAIN (ANALYZE, BUFFERS)
WITH active_reserved AS (
    SELECT c.material_id, c.production_order_id, c.reserved_qty
    FROM production_order_component c
    JOIN production_order po ON po.production_order_id = c.production_order_id
    WHERE po.status IN ('confirmed', 'in_progress')
)
SELECT m.material_id, m.name, m.available_qty, m.unit,
       SUM(r.reserved_qty) AS reserved_in_active_orders
FROM materials m
LEFT JOIN active_reserved r ON r.material_id = m.material_id
GROUP BY m.material_id, m.name, m.unit, m.available_qty
ORDER BY m.material_id;

--другий(без індексів): statuses_info
EXPLAIN (ANALYZE, BUFFERS)
WITH progress AS (
    SELECT co.customer_order_id, co.status, co.ordered_qty,
           COALESCE(SUM(pc.accepted_qty), 0) AS accepted_qty
    FROM customer_order co
    LEFT JOIN schemas s ON s.customer_order_id = co.customer_order_id
    LEFT JOIN production_order po ON po.schema_id = s.schema_id
    LEFT JOIN production_completion pc ON pc.production_order_id = po.production_order_id
    GROUP BY co.customer_order_id, co.status, co.ordered_qty
)
SELECT status, COUNT(*) AS orders, SUM(ordered_qty) AS ordered_qty, SUM(accepted_qty) AS accepted_qty,
       SUM(CASE WHEN status <> 'cancelled' THEN ordered_qty - accepted_qty ELSE 0 END) AS unresolved_qty
FROM progress
GROUP BY status
ORDER BY status;


-- З індексами

CREATE INDEX idx_production_order_status    ON production_order(status);
CREATE INDEX idx_production_order_schema_id ON production_order(schema_id);
ANALYZE production_order;



--перший(з ідексами): materials_info
EXPLAIN (ANALYZE, BUFFERS)
WITH active_reserved AS (
    SELECT c.material_id, c.production_order_id, c.reserved_qty
    FROM production_order_component c
    JOIN production_order po ON po.production_order_id = c.production_order_id
    WHERE po.status IN ('confirmed', 'in_progress')
)
SELECT m.material_id, m.name, m.available_qty, m.unit,
       SUM(r.reserved_qty) AS reserved_in_active_orders
FROM materials m
LEFT JOIN active_reserved r ON r.material_id = m.material_id
GROUP BY m.material_id, m.name, m.unit, m.available_qty
ORDER BY m.material_id;

--другий(з індексами): statuses_info
EXPLAIN (ANALYZE, BUFFERS)
WITH progress AS (
    SELECT co.customer_order_id, co.status, co.ordered_qty,
           COALESCE(SUM(pc.accepted_qty), 0) AS accepted_qty
    FROM customer_order co
    LEFT JOIN schemas s ON s.customer_order_id = co.customer_order_id
    LEFT JOIN production_order po ON po.schema_id = s.schema_id
    LEFT JOIN production_completion pc ON pc.production_order_id = po.production_order_id
    GROUP BY co.customer_order_id, co.status, co.ordered_qty
)
SELECT status, COUNT(*) AS orders, SUM(ordered_qty) AS ordered_qty, SUM(accepted_qty) AS accepted_qty,
       SUM(CASE WHEN status <> 'cancelled' THEN ordered_qty - accepted_qty ELSE 0 END) AS unresolved_qty
FROM progress
GROUP BY status
ORDER BY status;