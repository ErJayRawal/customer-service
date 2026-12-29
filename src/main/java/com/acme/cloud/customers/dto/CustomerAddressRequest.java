package com.acme.cloud.customers.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import jakarta.validation.constraints.Pattern;

import java.util.Locale;

public record CustomerAddressRequest(
        @Size(max = 50) String label,
        @NotBlank @Size(max = 200) String recipientName,
        @NotBlank @Size(max = 200) String addressLine1,
        @Size(max = 200) String addressLine2,
        @NotBlank @Size(max = 100) String locality,
        @Size(max = 100) String administrativeArea,
        @NotBlank @Size(max = 32) String postalCode,
        @NotBlank @Iso3166Alpha2 String countryCode,
        @Pattern(regexp = "^[+0-9(). -]{7,32}$") String phoneNumber,
        boolean defaultAddress
) {
    public CustomerAddressRequest {
        label = normalizeOptional(label);
        recipientName = normalize(recipientName);
        addressLine1 = normalize(addressLine1);
        addressLine2 = normalizeOptional(addressLine2);
        locality = normalize(locality);
        administrativeArea = normalizeOptional(administrativeArea);
        postalCode = normalize(postalCode);
        countryCode = countryCode == null ? null : countryCode.strip().toUpperCase(Locale.ROOT);
        phoneNumber = normalizeOptional(phoneNumber);
    }

    private static String normalize(String value) {
        return value == null ? null : value.strip();
    }

    private static String normalizeOptional(String value) {
        String normalized = normalize(value);
        return normalized == null || normalized.isEmpty() ? null : normalized;
    }
}
