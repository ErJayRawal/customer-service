package com.acme.cloud.customers.service;

import com.acme.cloud.customers.dto.CustomerAddressRequest;
import com.acme.cloud.customers.dto.CustomerAddressResponse;
import com.acme.cloud.customers.entity.Customer;
import com.acme.cloud.customers.entity.CustomerAddress;
import com.acme.cloud.customers.repository.CustomerAddressRepository;
import com.acme.cloud.customers.repository.CustomerIdentityRepository;
import com.acme.cloud.customers.repository.CustomerRepository;
import jakarta.enterprise.context.ApplicationScoped;
import jakarta.persistence.LockModeType;
import jakarta.transaction.Transactional;
import jakarta.ws.rs.NotFoundException;
import jakarta.ws.rs.WebApplicationException;

import java.util.List;
import java.util.UUID;

@ApplicationScoped
public class CustomerAddressService {

    private static final long MAX_ADDRESSES_PER_CUSTOMER = 50;

    private final CustomerIdentityRepository customerIdentityRepository;
    private final CustomerRepository customerRepository;
    private final CustomerAddressRepository customerAddressRepository;

    public CustomerAddressService(
            CustomerIdentityRepository customerIdentityRepository,
            CustomerRepository customerRepository,
            CustomerAddressRepository customerAddressRepository
    ) {
        this.customerIdentityRepository = customerIdentityRepository;
        this.customerRepository = customerRepository;
        this.customerAddressRepository = customerAddressRepository;
    }

    @Transactional
    public List<CustomerAddressResponse> getAddresses(String issuer, String subject) {
        Customer customer = findCustomer(issuer, subject);
        return customerAddressRepository.findByCustomer(customer).stream()
                .map(CustomerAddressService::toResponse)
                .toList();
    }

    @Transactional
    public CustomerAddressResponse createAddress(
            String issuer,
            String subject,
            CustomerAddressRequest request
    ) {
        Customer customer = lockCustomer(findCustomer(issuer, subject));
        if (customerAddressRepository.countByCustomer(customer) >= MAX_ADDRESSES_PER_CUSTOMER) {
            throw new WebApplicationException("A customer can save at most 50 addresses", 409);
        }

        boolean hasDefaultAddress = customerAddressRepository.findDefaultByCustomer(customer).isPresent();
        boolean makeDefault = request.defaultAddress() || !hasDefaultAddress;
        if (makeDefault) {
            clearDefaultAddress(customer);
        }

        CustomerAddress address = new CustomerAddress(customer, request, makeDefault);
        customerAddressRepository.persist(address);
        customerAddressRepository.flush();
        return toResponse(address);
    }

    @Transactional
    public CustomerAddressResponse updateAddress(
            String issuer,
            String subject,
            UUID addressId,
            CustomerAddressRequest request
    ) {
        Customer customer = lockCustomer(findCustomer(issuer, subject));
        CustomerAddress address = findOwnedAddress(addressId, customer);
        boolean makeDefault = request.defaultAddress() || address.isDefaultAddress();
        if (makeDefault) {
            clearDefaultAddress(customer);
        }
        address.updateFrom(request, makeDefault);
        customerAddressRepository.flush();
        return toResponse(address);
    }

    @Transactional
    public void deleteAddress(String issuer, String subject, UUID addressId) {
        Customer customer = lockCustomer(findCustomer(issuer, subject));
        CustomerAddress address = findOwnedAddress(addressId, customer);
        boolean wasDefault = address.isDefaultAddress();
        customerAddressRepository.delete(address);

        if (wasDefault) {
            customerAddressRepository.findFirstByCustomer(customer)
                    .ifPresent(nextDefault -> nextDefault.setDefaultAddress(true));
        }
    }

    private Customer findCustomer(String issuer, String subject) {
        return customerIdentityRepository.findByIssuerAndSubject(issuer, subject)
                .map(identity -> identity.getCustomer())
                .orElseThrow(() -> new NotFoundException("Customer profile not found"));
    }

    private Customer lockCustomer(Customer customer) {
        Customer lockedCustomer = customerRepository.findById(customer.getId(), LockModeType.PESSIMISTIC_WRITE);
        if (lockedCustomer == null) {
            throw new NotFoundException("Customer profile not found");
        }
        return lockedCustomer;
    }

    private CustomerAddress findOwnedAddress(UUID addressId, Customer customer) {
        return customerAddressRepository.findByIdAndCustomer(addressId, customer)
                .orElseThrow(() -> new NotFoundException("Customer address not found"));
    }

    private void clearDefaultAddress(Customer customer) {
        customerAddressRepository.findDefaultByCustomer(customer)
                .ifPresent(address -> address.setDefaultAddress(false));
    }

    private static CustomerAddressResponse toResponse(CustomerAddress address) {
        return new CustomerAddressResponse(
                address.getId(),
                address.getLabel(),
                address.getRecipientName(),
                address.getAddressLine1(),
                address.getAddressLine2(),
                address.getLocality(),
                address.getAdministrativeArea(),
                address.getPostalCode(),
                address.getCountryCode(),
                address.getPhoneNumber(),
                address.isDefaultAddress(),
                address.getCreatedAt(),
                address.getUpdatedAt()
        );
    }
}
