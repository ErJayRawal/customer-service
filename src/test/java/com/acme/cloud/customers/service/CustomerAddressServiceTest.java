package com.acme.cloud.customers.service;

import com.acme.cloud.customers.dto.CustomerAddressRequest;
import com.acme.cloud.customers.dto.CustomerProfileRequest;
import io.quarkus.test.junit.QuarkusTest;
import jakarta.inject.Inject;
import jakarta.ws.rs.NotFoundException;
import org.junit.jupiter.api.Test;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

@QuarkusTest
class CustomerAddressServiceTest {

    @Inject
    CustomerAddressService customerAddressService;

    @Inject
    CustomerProfileService customerProfileService;

    @Test
    void createsListsUpdatesAndDeletesAddressesWithOneDefault() {
        String issuer = "https://issuer.example/" + UUID.randomUUID();
        String subject = UUID.randomUUID().toString();
        customerProfileService.updateProfile(
                issuer, subject, new CustomerProfileRequest("Ada Lovelace", "ada@example.com")
        );

        var home = customerAddressService.createAddress(issuer, subject, address("Home", "12 Main Street", false));
        assertTrue(home.defaultAddress());
        assertNotNull(home.createdAt());

        var office = customerAddressService.createAddress(issuer, subject, address("Office", "34 Market Street", true));
        assertTrue(office.defaultAddress());
        assertFalse(customerAddressService.getAddresses(issuer, subject).get(0).id().equals(home.id()));
        assertFalse(customerAddressService.getAddresses(issuer, subject).get(1).defaultAddress());

        var retainedDefault = customerAddressService.updateAddress(
                issuer, subject, office.id(), address("Office", "34 Market Street", false)
        );
        assertTrue(retainedDefault.defaultAddress());

        var updatedOffice = customerAddressService.updateAddress(
                issuer, subject, office.id(), address("Office", "35 Market Street", true)
        );
        assertEquals("35 Market Street", updatedOffice.addressLine1());
        assertTrue(updatedOffice.defaultAddress());
        assertEquals("US", updatedOffice.countryCode());
        assertEquals("Apt 5", updatedOffice.addressLine2());

        customerAddressService.deleteAddress(issuer, subject, office.id());
        var remaining = customerAddressService.getAddresses(issuer, subject);
        assertEquals(1, remaining.size());
        assertEquals(home.id(), remaining.get(0).id());
        assertTrue(remaining.get(0).defaultAddress());
    }

    @Test
    void neverAllowsOneCustomerToReadOrMutateAnotherCustomersAddress() {
        String issuer = "https://issuer.example/" + UUID.randomUUID();
        String ownerSubject = UUID.randomUUID().toString();
        String otherSubject = UUID.randomUUID().toString();
        customerProfileService.updateProfile(
                issuer, ownerSubject, new CustomerProfileRequest("Owner", "owner@example.com")
        );
        customerProfileService.updateProfile(
                issuer, otherSubject, new CustomerProfileRequest("Other", "other@example.com")
        );
        var address = customerAddressService.createAddress(
                issuer, ownerSubject, address("Home", "12 Main Street", true)
        );

        assertTrue(customerAddressService.getAddresses(issuer, otherSubject).isEmpty());
        assertThrows(
                NotFoundException.class,
                () -> customerAddressService.updateAddress(
                        issuer, otherSubject, address.id(), address("Home", "99 Other Street", true)
                )
        );
        assertThrows(
                NotFoundException.class,
                () -> customerAddressService.deleteAddress(issuer, otherSubject, address.id())
        );
        assertEquals(
                "12 Main Street",
                customerAddressService.getAddresses(issuer, ownerSubject).get(0).addressLine1()
        );
    }

    @Test
    void requiresAnExistingCustomerProfileBeforeManagingAddresses() {
        assertThrows(
                NotFoundException.class,
                () -> customerAddressService.createAddress(
                        "https://issuer.example/" + UUID.randomUUID(),
                        UUID.randomUUID().toString(),
                        address("Home", "12 Main Street", true)
                )
        );
    }

    private static CustomerAddressRequest address(String label, String addressLine1, boolean defaultAddress) {
        return new CustomerAddressRequest(
                label,
                "Ada Lovelace",
                addressLine1,
                " Apt 5 ",
                "London",
                null,
                "SW1A 1AA",
                "us",
                "+1 (555) 123-4567",
                defaultAddress
        );
    }
}
