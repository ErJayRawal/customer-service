package com.acme.cloud.customers.dto;

import jakarta.validation.ConstraintValidator;
import jakarta.validation.ConstraintValidatorContext;

import java.util.Arrays;
import java.util.Locale;
import java.util.Set;
import java.util.stream.Collectors;

public class Iso3166Alpha2Validator implements ConstraintValidator<Iso3166Alpha2, String> {

    private static final Set<String> COUNTRY_CODES = Arrays.stream(Locale.getISOCountries())
            .collect(Collectors.toUnmodifiableSet());

    @Override
    public boolean isValid(String value, ConstraintValidatorContext context) {
        return value == null || COUNTRY_CODES.contains(value.toUpperCase(Locale.ROOT));
    }
}
