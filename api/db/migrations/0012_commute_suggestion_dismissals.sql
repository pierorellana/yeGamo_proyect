-- yeGamo migration 0012: trips the user declined to turn into a routine (RF-064, BR-025).
-- The suggestion itself is derived on demand from completed journeys and is never stored;
-- only the user's "no" is, so the same pattern is not offered again.

CREATE TABLE commute_suggestion_dismissals (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    origin      geography(Point, 4326) NOT NULL,
    destination geography(Point, 4326) NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX commute_suggestion_dismissals_user_idx
    ON commute_suggestion_dismissals (user_id);

COMMENT ON TABLE commute_suggestion_dismissals IS
    'Precise coordinates: stored only after locationConsent, deleted with the account.';
