-- Stores Week 1 offline calibration reports uploaded from eval_harness.py
-- Keeps real_human and synthetic cohorts strictly separated inside report_payload JSONB.

CREATE TABLE eval_reports (
    report_id       UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    course_id       VARCHAR(64)  NOT NULL REFERENCES courses(course_id) ON DELETE CASCADE,
    report_label    VARCHAR(128) NOT NULL,
    generated_at    TIMESTAMPTZ  NOT NULL,
    report_payload  JSONB        NOT NULL,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE INDEX idx_eval_reports_course_created
    ON eval_reports (course_id, created_at DESC);
