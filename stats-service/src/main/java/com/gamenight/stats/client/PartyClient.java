package com.gamenight.stats.client;

import com.gamenight.stats.dto.PartyResponse;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;

@FeignClient(name = "party-service")
public interface PartyClient {

    @GetMapping("/parties/{id}")
    PartyResponse getPartyById(@PathVariable("id") Long id);
}
