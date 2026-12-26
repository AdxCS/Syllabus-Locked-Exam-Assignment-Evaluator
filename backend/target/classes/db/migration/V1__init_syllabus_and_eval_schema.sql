-- Deliverable 1: Syllabus-Locked Exam & Assessment Assistant (Week 1 Foundation)
-- Enforces strict DPDP Act 2023 data minimization and course-level tenant isolation.

CREATE EXTENSION IF NOT EXISTS vector;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Courses (top-level isolation boundary)
CREATE TABLE courses (
    course_id       VARCHAR(64)  PRIMARY KEY,
    course_code     VARCHAR(32)  NOT NULL,
    title           VARCHAR(255) NOT NULL,
    academic_term   VARCHAR(64),
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- 2. Modules (scoped strictly under course_id via composite unique key)
CREATE TABLE modules (
    module_id       UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    course_id       VARCHAR(64)  NOT NULL REFERENCES courses(course_id) ON DELETE CASCADE,
    module_code     VARCHAR(64)  NOT NULL,
    title           VARCHAR(255) NOT NULL,
    sort_order      INTEGER      NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT uq_modules_course_code UNIQUE (course_id, module_code),
    CONSTRAINT uq_modules_course_module UNIQUE (course_id, module_id)
);

CREATE INDEX idx_modules_course_id ON modules (course_id, sort_order);

-- 3. Syllabus Documents (idempotent via sha256_hash per course; strictly typed digital assessment scope)
CREATE TABLE syllabus_documents (
    document_id             UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    course_id               VARCHAR(64)  NOT NULL,
    module_id               UUID         NOT NULL,
    file_name               VARCHAR(255) NOT NULL,
    content_type            VARCHAR(128) NOT NULL DEFAULT 'application/pdf',
    file_size_bytes         BIGINT       NOT NULL CHECK (file_size_bytes > 0),
    sha256_hash             CHAR(64)     NOT NULL CHECK (sha256_hash ~ '^[a-f0-9]{64}$'),
    typed_scope_confirmed   BOOLEAN      NOT NULL CHECK (typed_scope_confirmed = TRUE),
    page_count              INTEGER      NOT NULL CHECK (page_count > 0),
    created_at              TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT fk_syllabus_docs_course_module
        FOREIGN KEY (course_id, module_id) REFERENCES modules(course_id, module_id) ON DELETE CASCADE,
    CONSTRAINT uq_syllabus_docs_course_sha256 UNIQUE (course_id, sha256_hash)
);

CREATE INDEX idx_syllabus_docs_course_module ON syllabus_documents (course_id, module_id);

-- 4. Document Chunks (layout-aware per-page/slide chunks with HNSW vector + GIN tsvector hybrid retrieval)
CREATE TABLE document_chunks (
    chunk_id              UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    document_id           UUID         NOT NULL REFERENCES syllabus_documents(document_id) ON DELETE CASCADE,
    course_id             VARCHAR(64)  NOT NULL,
    module_id             UUID         NOT NULL,
    slide_or_page_number  INTEGER      NOT NULL CHECK (slide_or_page_number >= 1),
    chunk_index_in_page   INTEGER      NOT NULL CHECK (chunk_index_in_page >= 0),
    section_heading       VARCHAR(512),
    content_text          TEXT         NOT NULL,
    token_count           INTEGER      NOT NULL DEFAULT 0 CHECK (token_count >= 0),
    embedding             vector(1536) NOT NULL,
    search_tsv            tsvector     GENERATED ALWAYS AS (
        to_tsvector('english', coalesce(section_heading, '') || ' ' || content_text)
    ) STORED,
    created_at            TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT fk_document_chunks_course_module
        FOREIGN KEY (course_id, module_id) REFERENCES modules(course_id, module_id) ON DELETE CASCADE
);

-- HNSW cosine similarity index for semantic retrieval
CREATE INDEX idx_document_chunks_embedding_hnsw
    ON document_chunks USING hnsw (embedding vector_cosine_ops)
    WITH (m = 16, ef_construction = 64);

-- GIN full-text index for lexical retrieval
CREATE INDEX idx_document_chunks_search_tsv_gin
    ON document_chunks USING gin (search_tsv);

-- Composite B-tree index enforcing fast course_id + module_id filtering
CREATE INDEX idx_document_chunks_course_module_page
    ON document_chunks (course_id, module_id, slide_or_page_number, chunk_index_in_page);

-- 5. Student Submissions (DPDP Act 2023 compliant: zero raw names/roll numbers/emails; SHA-256 hash only)
CREATE TABLE student_submissions (
    submission_id            UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    course_id                VARCHAR(64)  NOT NULL REFERENCES courses(course_id) ON DELETE CASCADE,
    module_id                UUID,
    student_hash             CHAR(64)     NOT NULL CHECK (student_hash ~ '^[a-f0-9]{64}$'),
    question_ref             VARCHAR(128) NOT NULL,
    typed_answer_text        TEXT         NOT NULL,
    status                   VARCHAR(32)  NOT NULL CHECK (
        status IN ('SUBMITTED_AWAITING_GRADING', 'DRAFT_READY', 'APPROVED')
    ),
    ai_suggested_score       NUMERIC(5,2),
    professor_final_score    NUMERIC(5,2),
    override_delta           NUMERIC(5,2) GENERATED ALWAYS AS (
        professor_final_score - ai_suggested_score
    ) STORED,
    triggers_fired           TEXT[]       NOT NULL DEFAULT '{}',
    professor_dwell_time_ms  BIGINT       CHECK (professor_dwell_time_ms IS NULL OR professor_dwell_time_ms >= 0),
    created_at               TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at               TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT fk_student_submissions_course_module
        FOREIGN KEY (course_id, module_id) REFERENCES modules(course_id, module_id) ON DELETE SET NULL
);

CREATE INDEX idx_student_submissions_course_status
    ON student_submissions (course_id, status);

CREATE INDEX idx_student_submissions_student_hash
    ON student_submissions (course_id, student_hash);
