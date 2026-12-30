-- Runs as the owner, because the role that records an event may not write to the queue.
-- Moving an approved item to a new chart version must not notify anyone again.
CREATE FUNCTION app.enqueue_approval() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  INSERT INTO app.job(kind, item_id, request_key) VALUES ('approval_notification', NEW.item_id, NEW.request_key);
  RETURN NULL;
END;
$$;
COMMENT ON FUNCTION app.enqueue_approval() IS
  'Queues one notification per approval. Owner rights reviewed: it copies only the keys of an event that was just accepted.';
