package com.gamenight.stats.dto;

import java.time.LocalDate;

public class PartyResponse {
    private Long id;
    private String name;
    private String gameType;
    private LocalDate date;

    public PartyResponse() {}

    public Long getId() { return id; }
    public void setId(Long id) { this.id = id; }

    public String getName() { return name; }
    public void setName(String name) { this.name = name; }

    public String getGameType() { return gameType; }
    public void setGameType(String gameType) { this.gameType = gameType; }

    public LocalDate getDate() { return date; }
    public void setDate(LocalDate date) { this.date = date; }
}
