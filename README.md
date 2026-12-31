# ohio-brine-form15-extraction

AI-assisted workflow for turning Ohio Department of Natural Resources (ODNR) Surface Application Annual Report (Form 15) PDFs into a map-ready dataset of oilfield brine road application.

## Overview

This repository holds the data extraction and mapping code for the study:

> *From state records to accessible public maps: An AI-assisted workflow for mapping oilfield brine road application in Ohio and the sociodemographic characteristics of affected communities*

| File | Purpose |
|---|---|
| `01_form15_extraction_and_road_matching.ipynb` | Extracts records from Form 15 PDFs and matches them to Census roads (Python, Google Colab) |
| `02_mapping_and_summaries.R` | Joins the matched records to road shapefiles and summarizes brine volume (R) |

Run the notebook first, review the flagged road matches by hand, then run the R file.

The sociodemographic analysis described in the paper is not included in this repository.

## Workflow

| Step | What it does |
|---|---|
| **1. PDF to images** | Converts each PDF to one image per page at 300 DPI |
| **2. Image enhancement** | Doubles the image size, converts to grayscale, and sharpens |
| **3. Transcription** | Transcribes each page with **Qwen2.5-VL-7B-Instruct** (4-bit quantization, temperature 0.1) |
| **4. Parsing** | Converts the text to structured records with **GPT-4o** through a **LiteLLM** proxy (temperature 0) |
| **5. Combining files** | Merges the parsed CSV files from separate counties or batches |
| **6. Road matching** | Matches township and road names to **Census TIGER/Line** roads with `thefuzz` |
| **7. Manual review** | Done by hand, outside the code (see below) |
| **8. Mapping and summaries** | Creates road and county shapefiles and volume totals in R |

When one entry on a form lists several dates, the notebook creates one record per date and divides the volume equally among them.

## Part 1: Extraction and road matching (notebook)

The notebook runs on **Google Colab**. A **T4 GPU** is enough for transcription. The other steps do not need a GPU.

**1. Set up the project folder**

Create this structure in Google Drive:

```
<PROJECT_FOLDER>/
└── Workflow/
    ├── RawData/<COUNTY_OR_BATCH_NAME>/   # input Form 15 PDFs
    ├── 1_Images/                         # page images
    ├── 2_ImagesEnhanced/                 # enhanced images
    ├── 3_Extraction/                     # transcribed text
    ├── 4_DataParsing/                    # parsed CSVs, one per county or batch
    ├── 5_MergedData/                     # combined CSV
    ├── 6_DataCleaning/                   # Census road list
    └── 7_FinalData/                      # road-matched CSV
```

**2. Replace the placeholders**

Placeholders are written as `<LIKE_THIS>`. Most are in section 1, and the rest are in section 8. To run every step in one go, replace `<IMAGE_SUBFOLDER>`, `<OUTPUT_SUBFOLDER>`, and `<TEXT_SUBFOLDER>` with nothing, leaving empty quotation marks. Each step then reads from the folder that the previous step wrote to.

**3. Add your API key**

Save your LiteLLM key as `LITELLM_API_KEY` in Colab's Secrets panel, and set `base_url` in `LLM_CONFIG` to your proxy address. The model is written as `openai/GPT-4o`, which is the name used by the proxy in this study. Your proxy may use a different name.

**4. Add the Census road list**

Download the TIGER/Line road shapefiles for Ohio and create a CSV with the columns `County_Name`, `Township_Name`, and `FULLNAME`. Save it as `6_DataCleaning/Tiger_roads_compound_key.csv`.

**5. Choose the steps and run**

Set the steps you want to `True`, then run all of the cells in order:

```python
RUN_STEPS = {
    "convert_pdfs": True,
    "enhance_images": True,
    "run_qwen": True,
    "parse_text": True,
    "merge_csvs": True,
    "clean_and_match": True,
}
```

The notebook lists any files that could not be parsed. Check these by hand.

## Manual review

Some corrections in the study were made by hand and cannot be reproduced from the code alone:

- Road matches scoring below 85 were checked against the original forms and corrected where needed. The notebook marks these rows as `True` in the `needs_review` column.
- Roads mapped to the wrong county were corrected.
- All Ashtabula County forms were checked, and volumes were corrected where they differed.

After your review, save the corrected file as `data/final_with_road_matches.csv` for use in Part 2.

## Part 2: Mapping and summaries (R)

**1. Add the input files**

| Input | Default location |
|---|---|
| Reviewed records from Part 1 | `data/final_with_road_matches.csv` |
| Census TIGER/Line road shapefiles | `data/tiger_roads/` |
| [Ohio township boundaries](https://maps.ohio.gov/portal/home/item.html?id=5ccd2376260c47cfaa5b6563e0a5a6f9), with a `twp_name` column | `data/Ohio_Township_Boundaries/` |
| Ohio county boundaries, with a `county` column | `data/Ohio_County_Boundaries/` |

To use other locations, edit the paths at the top of the file.

**2. Run the file**

The results are saved in `output/`:

| File | Contents |
|---|---|
| `brine_roads.shp` | Mapped road segments with yearly and cumulative volume |
| `brine_counties.shp` | County boundaries with brine volume by year |
| `brine_volume_by_county_year.csv` | Volume by county and year |
| `unmapped_roads.csv` | Roads that could not be joined to a shapefile |

## Main columns in the matched dataset

| Column | Description |
|---|---|
| `source_file` | Name of the transcribed text file |
| `year` | Reporting year |
| `holder_name`, `holder_county` | Permit holder's name and county |
| `record_type` | `SPREADING` (Section II) or `WELL_SOURCE` (Section IV) |
| `app_county`, `app_township` | County and township of application, as extracted |
| `app_county_clean` | Application county, or the permit holder's county if blank |
| `complete_road` | Full road description from the form |
| `app_road` | Road name used for matching |
| `segment_start`, `segment_end` | Crossroads where application began and ended, if given |
| `app_date` | Date of application |
| `original_date_string` | Date text before entries with several dates were split |
| `app_quantity` | Volume in barrels (1 barrel = 42 U.S. gallons) |
| `well_name`, `well_permit_num` | Source well name and permit number |
| `map_status` | Whether the record has the location details needed for mapping |
| `matched_township`, `matched_road` | Best match in the Census road list |
| `match_score` | Road match score, from 0 to 100 |
| `match_note` | Reason that no match was made, if any |
| `needs_review` | `True` for application records with a road match score below 85 |

No road match is attempted when the township match scores below 70.

## Dependencies

- **Python:** the first notebook cell installs the packages that Colab does not already include: `pdf2image`, `poppler-utils`, `transformers`, `accelerate`, `bitsandbytes`, `qwen-vl-utils`, `opencv-python-headless`, `litellm`, and `thefuzz`.
- **R:** `dplyr`, `readr`, `sf`, and `stringr`.

## Data availability

- **Interactive map:** [Ohio Oilfield Brine Road Application Map (2010–2024)](https://experience.arcgis.com/experience/3558b0c3c67642b6971e44e54ba5f1b8)
- **Form 15 records:** available from ODNR on request

## Limitations

- **Extraction accuracy:** no overall accuracy rate has been measured. Check important records against the original forms.
- **Source quality:** the forms include handwriting, poor scans, and custom tables, all of which affect transcription.
- **Repeatability:** transcription uses random sampling, so repeated runs may differ slightly.
- **Road length:** most forms do not name crossroads. The map shows every segment of the listed road that touches the named township, which may overstate the treated length.
- **Volumes:** for entries with a date, a missing or non-numeric volume, such as "1,200" with a comma, is saved as 0. Treat zeros as unknown and check them against the form. Zero volumes were not kept in the study's final dataset.
- **Date ranges:** a range such as "6/1-6/5" is read as two dates, not five.
- **Long forms:** a form may fail to parse if the output is longer than 4,096 tokens.
- **Missing records:** a missing form does not show that no brine was applied.
- **Privacy:** parsing sends the form text to a hosted model. Forms may include names or contact details, so check your data handling rules first.

## Citation

```bibtex
@unpublished{ohio_brine_form15,
  title  = {From state records to accessible public maps: An AI-assisted workflow for mapping oilfield brine road application in Ohio and the sociodemographic characteristics of affected communities},
  author = {Chang, Gregory C. and Salau, Oluwadamilola and Duan, Yuehua and Donovan, Celia P. and Quist, Arbor JL},
  note   = {Manuscript in preparation}
}
```

## License

MIT License. See [LICENSE](LICENSE) for details.

## Acknowledgments

Developed at **The Ohio State University**. We thank the Ohio Department of Natural Resources for providing the Form 15 records. This work uses Qwen2.5-VL, LiteLLM, thefuzz, and U.S. Census Bureau TIGER/Line data.
