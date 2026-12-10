/* =============================================================================
   RideLake | 02_landing/01_file_formats.sql
   How Snowflake parses each vendor format. One format per FILE SHAPE, not per vendor:
     FF_CSV_HEADER     SwiftRide + fleet reference   comma, 1 header row, "quoted" addresses
     FF_PIPE_NOHEADER  MedMove                       pipe |, no header
     FF_JSON           CareWheels                    NDJSON: one JSON object per line
     FF_CSV_TRAILER    TransitPlus                   comma, header, last row TRAILER,<count>
   Variable: <% db %>. Run as RL_RIDELAKE_ADMIN. Safe to re-run (CREATE OR REPLACE is fine for
   file formats: pipes read the format by name at load time).
   ============================================================================= */

USE ROLE RL_RIDELAKE_ADMIN;

CREATE OR REPLACE FILE FORMAT <% db %>.LANDING.FF_CSV_HEADER
  TYPE                         = CSV
  FIELD_DELIMITER              = ','
  SKIP_HEADER                  = 1
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  EMPTY_FIELD_AS_NULL          = TRUE
  NULL_IF                      = ('')
  TRIM_SPACE                   = TRUE
  ENCODING                     = 'UTF8'
  COMMENT = 'RideLake: comma CSV with one header row (SwiftRide, fleet reference)';

CREATE OR REPLACE FILE FORMAT <% db %>.LANDING.FF_PIPE_NOHEADER
  TYPE                         = CSV
  FIELD_DELIMITER              = '|'
  SKIP_HEADER                  = 0
  EMPTY_FIELD_AS_NULL          = TRUE
  NULL_IF                      = ('')
  TRIM_SPACE                   = TRUE
  ENCODING                     = 'UTF8'
  COMMENT = 'RideLake: pipe-delimited, no header (MedMove)';

CREATE OR REPLACE FILE FORMAT <% db %>.LANDING.FF_JSON
  TYPE                         = JSON
  STRIP_OUTER_ARRAY            = FALSE        -- NDJSON: each line is its own object
  COMMENT = 'RideLake: newline-delimited JSON (CareWheels)';

CREATE OR REPLACE FILE FORMAT <% db %>.LANDING.FF_CSV_TRAILER
  TYPE                           = CSV
  FIELD_DELIMITER                = ','
  SKIP_HEADER                    = 1
  FIELD_OPTIONALLY_ENCLOSED_BY   = '"'
  EMPTY_FIELD_AS_NULL            = TRUE
  NULL_IF                        = ('')
  TRIM_SPACE                     = TRUE
  ERROR_ON_COLUMN_COUNT_MISMATCH = FALSE      -- the TRAILER,<n> row has only 2 columns
  ENCODING                       = 'UTF8'
  COMMENT = 'RideLake: comma CSV with header and a TRAILER,<count> last row (TransitPlus)';
