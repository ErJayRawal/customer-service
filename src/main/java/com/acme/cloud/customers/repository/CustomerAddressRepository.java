package com.acme.cloud.customers.repository;

import com.acme.cloud.customers.entity.Customer;
import com.acme.cloud.customers.entity.CustomerAddress;
import io.quarkus.hibernate.orm.panache.PanacheRepository;
import jakarta.enterprise.context.ApplicationScoped;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

@ApplicationScoped
public class CustomerAddressRepository implements PanacheRepository<CustomerAddress> {

    public List<CustomerAddress> findByCustomer(Customer customer) {
        return find("customer = ?1 order by defaultAddress desc, createdAt asc, id asc", customer).list();
    }

    public Optional<CustomerAddress> findByIdAndCustomer(UUID id, Customer customer) {
        return find("id = ?1 and customer = ?2", id, customer).firstResultOptional();
    }

    public long countByCustomer(Customer customer) {
        return count("customer", customer);
    }

    public Optional<CustomerAddress> findFirstByCustomer(Customer customer) {
        return find("customer = ?1 order by createdAt asc, id asc", customer).firstResultOptional();
    }

    public Optional<CustomerAddress> findDefaultByCustomer(Customer customer) {
        return find("customer = ?1 and defaultAddress = true", customer).firstResultOptional();
    }
}
