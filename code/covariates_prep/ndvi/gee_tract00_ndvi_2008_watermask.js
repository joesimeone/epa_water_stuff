// ===========================================================================
// PURPOSE: 2008 NDVI on 2000 census tracts (CONUS + AK + HI), water-masked.
//
// Same method as the delivered 2010 NDVI
// (tract2010_L5L7C2L2_NDVI_mean_median_max_2008_watermask.csv; see
// data/covariates/nvdi/Metadata_NDVI_2008_national.docx):
//   gee_tract_ndvi_2008.js (Landsat 5 + 7 C2 L2, QA masks, per-pixel 2008
//   mean / median / max / count) plus the Hansen datamask water mask applied
//   to the per-pixel composite before the tract reduction.
//
// Tracts: upload data/covariates_tr2000/ndvi/gee_upload/gee_tract00_national.zip
// (export_tracts_for_gee.R: the 2000 build's cartographic boundary tracts,
// 65,322 with geometry) as a table asset. Has GISJOIN and GEOID.
//
// Water mask: datamask == 1 (land only), as the metadata describes.
// gee_check_watermask_2010.js confirmed (2026-12-04) that this reproduces the
// delivered 2010 values on 8 test tracts to rounding (see its header).
// ===========================================================================

// ---------------------------
// Inputs
// ---------------------------
var tracts2000 = ee.FeatureCollection("projects/YOUR_PROJECT/assets/gee_tract00_national"); // has GISJOIN, GEOID

var year = 2008;
var start = ee.Date.fromYMD(year, 1, 1);
var end   = start.advance(1, "year");

// Landsat C2 L2 collections
var l5 = ee.ImageCollection("LANDSAT/LT05/C02/T1_L2");
var l7 = ee.ImageCollection("LANDSAT/LE07/C02/T1_L2");

// Hansen Global Forest Change datamask: 0 = no data, 1 = land, 2 = permanent water
var datamask = ee.Image("UMD/hansen/global_forest_change_2025_v1_13").select("datamask");
var WATER_MASK = datamask.eq(1); // confirmed by gee_check_watermask_2010.js

// ---------------------------
// Shared masking for C2 L2
// ---------------------------
function maskC2L2(img) {
  var qa = img.select("QA_PIXEL");

  // Mask out: Fill, Dilated Cloud, Cloud, Cloud Shadow, Snow
  var fill        = qa.bitwiseAnd(1 << 0).neq(0);
  var dilated     = qa.bitwiseAnd(1 << 1).neq(0);
  var cloud       = qa.bitwiseAnd(1 << 3).neq(0);
  var cloudShadow = qa.bitwiseAnd(1 << 4).neq(0);
  var snow        = qa.bitwiseAnd(1 << 5).neq(0);

  var mask = fill.or(dilated).or(cloud).or(cloudShadow).or(snow).not();

  // Remove radiometrically saturated pixels
  var sat = img.select("QA_RADSAT").eq(0);

  return img.updateMask(mask).updateMask(sat);
}

// ---------------------------
// NDVI (C2 L2 SR scaling; Landsat 5 TM and 7 ETM+ both use SR_B3 red, SR_B4 NIR)
// reflectance = DN * 2.75e-05 + (-0.2)
// ---------------------------
function addNDVI(img) {
  var red = img.select("SR_B3").multiply(2.75e-05).add(-0.2);
  var nir = img.select("SR_B4").multiply(2.75e-05).add(-0.2);
  var ndvi = nir.subtract(red).divide(nir.add(red)).rename("NDVI");
  return img.addBands(ndvi).select(["NDVI"]);
}

// ---------------------------
// Build merged annual NDVI stack (L5 + L7)
// ---------------------------
var ndviL5 = l5.filterDate(start, end).map(maskC2L2).map(addNDVI);
var ndviL7 = l7.filterDate(start, end).map(maskC2L2).map(addNDVI);
var annualNDVI = ndviL5.merge(ndviL7);

print("L5 scenes:", ndviL5.size());
print("L7 scenes:", ndviL7.size());
print("Total scenes:", annualNDVI.size());

// ---------------------------
// Annual per-pixel summaries across time
// ---------------------------
var summaryImg = annualNDVI.mean().rename("ndvi_mean")
  .addBands(annualNDVI.median().rename("ndvi_median"))
  .addBands(annualNDVI.max().rename("ndvi_max"))
  .addBands(annualNDVI.count().rename("nobs"));

// ---------------------------
// Water mask (new vs gee_tract_ndvi_2008.js): keep land pixels only
// ---------------------------
var summaryMasked = summaryImg.updateMask(WATER_MASK);

// ---------------------------
// Reduce to tracts (same settings as the 2010 run)
// ---------------------------
var reduced = summaryMasked.reduceRegions({
  collection: tracts2000,
  reducer: ee.Reducer.mean().forEachBand(summaryMasked),
  crs: summaryImg.projection(),
  scale: 30,
  tileScale: 8
});

print("Reduced first feature:", reduced.first());

var tractStats = reduced.map(function (f) {
  return ee.Feature(null, {
    GISJOIN: f.get("GISJOIN"),
    GEOID: f.get("GEOID"),
    year: year,
    ndvi_mean: f.get("ndvi_mean"),
    ndvi_median: f.get("ndvi_median"),
    ndvi_max: f.get("ndvi_max"),
    nobs_mean: f.get("nobs")
  });
});

// ---------------------------
// Export
// ---------------------------
// (No maxPixels: that's an image-export option, and table exports reject it.)
Export.table.toDrive({
  collection: tractStats,
  description: "tract2000_L5L7C2L2_NDVI_mean_median_max_" + year + "_watermask",
  fileFormat: "CSV"
});
