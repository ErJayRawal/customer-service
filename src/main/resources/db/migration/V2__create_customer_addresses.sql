CREATE TABLE customer_addresses
(
    id                  UUID PRIMARY KEY,
    customer_id         UUID                     NOT NULL,
    label               VARCHAR(50),
    recipient_name      VARCHAR(200)             NOT NULL,
    address_line1       VARCHAR(200)             NOT NULL,
    address_line2       VARCHAR(200),
    locality            VARCHAR(100)             NOT NULL,
    administrative_area VARCHAR(100),
    postal_code         VARCHAR(32)              NOT NULL,
    country_code        VARCHAR(2)               NOT NULL,
    phone_number        VARCHAR(32),
    is_default          BOOLEAN                  NOT NULL DEFAULT FALSE,
    created_at          TIMESTAMP WITH TIME ZONE NOT NULL,
    updated_at          TIMESTAMP WITH TIME ZONE NOT NULL,
    CONSTRAINT fk_customer_address_customer
        FOREIGN KEY (customer_id) REFERENCES customers (id) ON DELETE CASCADE
);

CREATE INDEX idx_customer_addresses_customer_created
    ON customer_addresses (customer_id, created_at, id);
