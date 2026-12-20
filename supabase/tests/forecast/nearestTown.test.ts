import { test } from "node:test";
import assert from "node:assert/strict";
import { nearestTown, placeName, type Place } from "../../../scripts/osm/nearestTown.ts";

test("Census place names lose their legal suffix", () => {
  assert.equal(placeName("Abbeville city"), "Abbeville");
  assert.equal(placeName("Indianapolis city (balance)"), "Indianapolis");
  assert.equal(placeName("New Weston village"), "New Weston");
  assert.equal(placeName("Pierson town"), "Pierson");
  assert.equal(placeName("Fort White CDP"), "Fort White");
  assert.equal(placeName("Oklahoma City city"), "Oklahoma City");
});

test("nearest town prefers a real town, stays in-state and within range", () => {
  const places: Place[] = [
    { state: "OH", name: "Tiny CDP place", lat: 40.32, lon: -84.63, incorporated: false },
    { state: "OH", name: "Townsville", lat: 40.33, lon: -84.66, incorporated: true },
    { state: "IN", name: "Over The Line", lat: 40.318, lon: -84.634, incorporated: true },
  ];
  assert.equal(nearestTown(places, "OH", 40.3186, -84.6338)?.name, "Townsville");
  assert.equal(nearestTown(places, "OH", 42.0, -84.6), null);
});
