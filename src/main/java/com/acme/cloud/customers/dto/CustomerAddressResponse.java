package com.acme.cloud.customers.dto;

import java.time.Instant;
import java.util.UUID;

public record CustomerAddressResponse(
        UUID id,
        String label,
        String recipientName,
        String addressLine1,
        String addressLine2,
        String locality,
        String administrativeArea,
        String postalCode,
        String countryCode,
        String phoneNumber,
        boolean defaultAddress,
        Instant createdAt,
        Instant updatedAt
) {
}
