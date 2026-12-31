# 02_mapping_and_summaries.R
#
# Joins the matched oilfield brine records to Census roads and creates:
#   1. a road-level shapefile for the public map
#   2. brine volume by county and year
#   3. a county-level shapefile
#
# Run this after 01_form15_extraction_and_road_matching.ipynb.
#
# Manual corrections were made outside this code. Ashtabula County volumes and
# road matches scoring below 85 were checked against the original forms, and
# roads mapped to the wrong county were corrected.

library(dplyr)
library(readr)
library(sf)
library(stringr)

# ---- Settings: edit these paths ----------------------------------------------

RECORDS_CSV   <- "data/final_with_road_matches.csv"
ROADS_DIR     <- "data/tiger_roads"   # Census TIGER/Line road shapefiles
TOWNSHIPS_SHP <- "data/Ohio_Township_Boundaries/Ohio_Township_Boundaries.shp"
COUNTIES_SHP  <- "data/Ohio_County_Boundaries/Ohio_County_Boundaries.shp"
OUTPUT_DIR    <- "output"
FIRST_YEAR    <- 2010

dir.create(OUTPUT_DIR, showWarnings = FALSE, recursive = TRUE)

# ---- Helper functions --------------------------------------------------------

# Same abbreviations as the road matching step in the notebook.
abbreviations <- c(
  Road = "Rd", Township = "Twp", Highway = "Hwy", Street = "St",
  Avenue = "Ave", Drive = "Dr", Lane = "Ln", Boulevard = "Blvd",
  Court = "Ct", Circle = "Cir", Place = "Pl", Terrace = "Ter",
  North = "N", South = "S", East = "E", West = "W"
)

clean_text <- function(x) {
  x %>%
    str_to_lower() %>%
    str_remove_all("[[:punct:]]") %>%
    str_squish()
}

clean_road <- function(x) {
  x <- as.character(x)
  for (word in names(abbreviations)) {
    pattern <- regex(paste0("\\b", word, "\\b"), ignore_case = TRUE)
    x <- str_replace_all(x, pattern, abbreviations[[word]])
  }
  clean_text(x)
}

clean_township <- function(x) {
  x %>%
    as.character() %>%
    str_squish() %>%
    str_remove(regex("\\s+(twp|township)\\.?$", ignore_case = TRUE)) %>%
    clean_text()
}

# ---- 1. Load the records -----------------------------------------------------

records <- read_csv(RECORDS_CSV, show_col_types = FALSE) %>%
  filter(record_type != "WELL_SOURCE", !is.na(matched_road)) %>%
  mutate(
    brine_year   = as.integer(year),
    app_quantity = round(suppressWarnings(as.numeric(app_quantity))),
    match_score  = suppressWarnings(as.numeric(match_score)),
    road_clean   = clean_road(matched_road)
  ) %>%
  filter(brine_year >= FIRST_YEAR)

# ---- 2. Total volume by road and year ----------------------------------------

road_year <- records %>%
  group_by(app_county_clean, app_township, brine_year, road_clean) %>%
  summarise(
    volume_bbl     = sum(app_quantity, na.rm = TRUE),
    n_applications = n(),
    avg_score      = round(mean(match_score, na.rm = TRUE)),
    original_text  = first(na.omit(complete_road)),
    .groups = "drop"
  ) %>%
  mutate(join_key = paste(road_clean, clean_township(app_township), sep = "_")) %>%
  group_by(join_key) %>%
  mutate(cumulative_bbl = sum(volume_bbl)) %>%
  ungroup()

# ---- 3. Join the records to roads --------------------------------------------

townships <- st_read(TOWNSHIPS_SHP, quiet = TRUE) %>%
  st_transform(4269) %>%
  transmute(township_clean = clean_township(twp_name))

map_one_file <- function(path) {
  roads <- st_read(path, quiet = TRUE)
  if (!"FULLNAME" %in% names(roads)) return(NULL)
  
  roads %>%
    select(FULLNAME) %>%
    filter(!is.na(FULLNAME)) %>%
    st_transform(4269) %>%
    # Keep every road segment that touches a township.
    st_join(townships, left = FALSE) %>%
    mutate(join_key = paste(clean_road(FULLNAME), township_clean, sep = "_")) %>%
    inner_join(road_year, by = "join_key")
}

road_files <- list.files(ROADS_DIR, pattern = "\\.shp$",
                         recursive = TRUE, full.names = TRUE)
if (length(road_files) == 0) stop("No road shapefiles found in ROADS_DIR.")

mapped_roads <- bind_rows(lapply(road_files, map_one_file))
if (nrow(mapped_roads) == 0) stop("No records matched a road.")

# Shapefile column names are limited to 10 characters.
road_map <- mapped_roads %>%
  transmute(
    Year       = brine_year,
    Road_Name  = road_clean,
    Township   = str_to_title(app_township),
    County     = app_county_clean,
    Volume     = as.integer(volume_bbl),
    Cumul_Vol  = as.integer(cumulative_bbl),
    Apps       = as.integer(n_applications),
    Orig_Txt   = original_text,
    TIGER_Name = FULLNAME,
    Accuracy   = avg_score   # road match score, not extraction accuracy
  ) %>%
  st_transform(4326)         # WGS 84, for ArcGIS Online

st_write(road_map, file.path(OUTPUT_DIR, "brine_roads.shp"), delete_layer = TRUE)

# ---- 4. Volume by county and year --------------------------------------------

county_year <- road_year %>%
  mutate(county = str_to_title(app_county_clean)) %>%
  group_by(county, brine_year) %>%
  summarise(Yearly_bbl = sum(volume_bbl), .groups = "drop") %>%
  group_by(county) %>%
  mutate(Total_bbl = sum(Yearly_bbl)) %>%
  ungroup() %>%
  rename(year = brine_year)

write_csv(county_year, file.path(OUTPUT_DIR, "brine_volume_by_county_year.csv"))

county_map <- st_read(COUNTIES_SHP, quiet = TRUE) %>%
  left_join(county_year, by = "county")

st_write(county_map, file.path(OUTPUT_DIR, "brine_counties.shp"), delete_layer = TRUE)

# ---- 5. Checks ---------------------------------------------------------------

unmapped <- road_year %>% filter(!join_key %in% mapped_roads$join_key)
write_csv(unmapped, file.path(OUTPUT_DIR, "unmapped_roads.csv"))

message("Road and year groups: ", nrow(road_year))
message("Groups not mapped: ", nrow(unmapped))
print(distinct(county_year, county, Total_bbl))