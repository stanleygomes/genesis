-- Records what was decided about each email of emails.json, so it is not read again:
-- [{"id": "<Gmail message id>", "from", "subject", "received_at", "verdict": "task|skip",
--   "title", "due", "task_id"}]; the last three only for a task.
INSERT INTO inbox_messages
  (message_id, received_at, sender, subject, verdict, title, due, task_id, decided_at)
SELECT value ->> 'id', value ->> 'received_at', value ->> 'from', value ->> 'subject',
  value ->> 'verdict', value ->> 'title', value ->> 'due', value ->> 'task_id',
  datetime('now', 'localtime')
FROM json_each(CAST(readfile('emails.json') AS TEXT)) WHERE true
ON CONFLICT (message_id) DO NOTHING
RETURNING verdict, subject;
