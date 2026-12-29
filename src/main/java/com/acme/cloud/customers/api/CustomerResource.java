package com.acme.cloud.customers.api;

import com.acme.cloud.customers.dto.CustomerAddressRequest;
import com.acme.cloud.customers.dto.CustomerAddressResponse;
import com.acme.cloud.customers.dto.CustomerProfileRequest;
import com.acme.cloud.customers.dto.CustomerProfileResponse;
import com.acme.cloud.customers.service.CustomerAddressService;
import com.acme.cloud.customers.service.CustomerProfileService;
import io.quarkus.security.Authenticated;
import io.quarkus.security.identity.SecurityIdentity;
import org.eclipse.microprofile.config.inject.ConfigProperty;
import org.eclipse.microprofile.openapi.annotations.Operation;
import org.eclipse.microprofile.openapi.annotations.enums.SecuritySchemeType;
import org.eclipse.microprofile.openapi.annotations.responses.APIResponse;
import org.eclipse.microprofile.openapi.annotations.security.SecurityRequirement;
import org.eclipse.microprofile.openapi.annotations.security.SecurityScheme;
import org.eclipse.microprofile.openapi.annotations.tags.Tag;
import jakarta.inject.Inject;
import jakarta.validation.Valid;
import jakarta.ws.rs.DELETE;
import jakarta.ws.rs.GET;
import jakarta.ws.rs.POST;
import jakarta.ws.rs.PUT;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.PathParam;
import jakarta.ws.rs.core.Response;
import jakarta.ws.rs.core.UriInfo;

import java.util.List;
import java.util.UUID;

@Path("/api/v1/customers")
@Authenticated
@Tag(name = "Customers", description = "Authenticated customer profiles and saved addresses")
@SecurityScheme(
        securitySchemeName = "BearerAuth",
        type = SecuritySchemeType.HTTP,
        scheme = "bearer",
        bearerFormat = "JWT"
)
@SecurityRequirement(name = "BearerAuth")
public class CustomerResource {

    @Inject
    CustomerProfileService customerProfileService;

    @Inject
    CustomerAddressService customerAddressService;

    @Inject
    SecurityIdentity identity;

    @Inject
    UriInfo uriInfo;

    @ConfigProperty(name = "customer.identity.issuer")
    String issuer;

    @GET
    @Path("/me")
    @Operation(summary = "Get my customer profile")
    @APIResponse(responseCode = "200", description = "The authenticated customer's profile")
    @APIResponse(responseCode = "401", description = "Missing or invalid bearer token")
    @APIResponse(responseCode = "404", description = "Profile has not been created")
    public CustomerProfileResponse getMyProfile() {
        return customerProfileService.getProfile(issuer, identity.getPrincipal().getName());
    }

    @PUT
    @Path("/me")
    @Operation(summary = "Create or update my customer profile")
    @APIResponse(responseCode = "200", description = "The existing profile was updated")
    @APIResponse(responseCode = "201", description = "The profile was created")
    @APIResponse(responseCode = "400", description = "Profile fields failed validation")
    @APIResponse(responseCode = "401", description = "Missing or invalid bearer token")
    public Response putMyProfile(@Valid CustomerProfileRequest request) {
        CustomerProfileService.ProfileUpdateResult result =
                customerProfileService.updateProfile(issuer, identity.getPrincipal().getName(), request);
        Response.ResponseBuilder response = Response.status(
                result.created() ? Response.Status.CREATED : Response.Status.OK
        ).entity(result.profile());
        if (result.created()) {
            response.location(uriInfo.getAbsolutePath());
        }
        return response.build();
    }

    @GET
    @Path("/me/addresses")
    @Operation(summary = "List my saved addresses")
    @APIResponse(responseCode = "200", description = "Saved addresses, with the default address first")
    @APIResponse(responseCode = "401", description = "Missing or invalid bearer token")
    @APIResponse(responseCode = "404", description = "Customer profile has not been created")
    public List<CustomerAddressResponse> getMyAddresses() {
        return customerAddressService.getAddresses(issuer, identity.getPrincipal().getName());
    }

    @POST
    @Path("/me/addresses")
    @Operation(
            summary = "Add a saved address",
            description = "The first address is made default. At most 50 addresses can be saved per customer."
    )
    @APIResponse(responseCode = "201", description = "The address was created")
    @APIResponse(responseCode = "400", description = "Address fields failed validation")
    @APIResponse(responseCode = "401", description = "Missing or invalid bearer token")
    @APIResponse(responseCode = "404", description = "Customer profile has not been created")
    @APIResponse(responseCode = "409", description = "The customer already has 50 saved addresses")
    public Response createMyAddress(@Valid CustomerAddressRequest request) {
        CustomerAddressResponse address = customerAddressService.createAddress(
                issuer, identity.getPrincipal().getName(), request
        );
        return Response.created(uriInfo.getAbsolutePathBuilder().path(address.id().toString()).build())
                .entity(address)
                .build();
    }

    @PUT
    @Path("/me/addresses/{addressId}")
    @Operation(
            summary = "Replace one of my saved addresses",
            description = "Address ownership is checked against the authenticated customer. A default address remains default unless another address is made default."
    )
    @APIResponse(responseCode = "200", description = "The address was updated")
    @APIResponse(responseCode = "400", description = "Address fields or address ID failed validation")
    @APIResponse(responseCode = "401", description = "Missing or invalid bearer token")
    @APIResponse(responseCode = "404", description = "Profile or owned address was not found")
    public CustomerAddressResponse updateMyAddress(
            @PathParam("addressId") UUID addressId,
            @Valid CustomerAddressRequest request
    ) {
        return customerAddressService.updateAddress(
                issuer, identity.getPrincipal().getName(), addressId, request
        );
    }

    @DELETE
    @Path("/me/addresses/{addressId}")
    @Operation(
            summary = "Delete one of my saved addresses",
            description = "Deleting the default address promotes the oldest remaining address."
    )
    @APIResponse(responseCode = "204", description = "The address was deleted")
    @APIResponse(responseCode = "401", description = "Missing or invalid bearer token")
    @APIResponse(responseCode = "404", description = "Profile or owned address was not found")
    public Response deleteMyAddress(@PathParam("addressId") UUID addressId) {
        customerAddressService.deleteAddress(issuer, identity.getPrincipal().getName(), addressId);
        return Response.noContent().build();
    }
}
