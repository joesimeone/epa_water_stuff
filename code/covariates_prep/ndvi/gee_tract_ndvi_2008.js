// ===========================================================================
// NOTE: This is the EARLIER, UNMASKED 2010 NDVI script (output
// tract2010_L5L7C2L2_NDVI_mean_median_max_2008.csv). The delivered 2010 file
// (..._2008_watermask.csv) also masked the per-pixel composite with the Hansen
// datamask before the tract reduction (see Metadata_NDVI_2008_national.docx).
// That step isn't in this script. For 2000 tracts use
// gee_tract00_ndvi_2008_watermask.js. gee_check_watermask_2010.js confirmed
// that adding the Hansen datamask == 1 mask reproduces the delivered values.
// ===========================================================================

// ---------------------------
// Inputs
// ---------------------------
var tracts2010 = ee.FeatureCollection("projects/YOUR_PROJECT/assets/US_tract_2010_new"); // has GISJOIN

var year = 2008;
var start = ee.Date.fromYMD(year, 1, 1);
var end   = start.advance(1, "year");

// Landsat C2 L2 collections
var l5 = ee.ImageCollection("LANDSAT/LT05/C02/T1_L2");
var l7 = ee.ImageCollection("LANDSAT/LE07/C02/T1_L2");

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
// NDVI per sensor (C2 L2 SR scaling)
// reflectance = DN * 2.75e-05 + (-0.2)
// ---------------------------
function addNDVI_L5(img) {
  var red = img.select("SR_B3").multiply(2.75e-05).add(-0.2);
  var nir = img.select("SR_B4").multiply(2.75e-05).add(-0.2);
  var ndvi = nir.subtract(red).divide(nir.add(red)).rename("NDVI");
  return img.addBands(ndvi).select(["NDVI"]);
}

function addNDVI_L7(img) {
  var red = img.select("SR_B3").multiply(2.75e-05).add(-0.2);
  var nir = img.select("SR_B4").multiply(2.75e-05).add(-0.2);
  var ndvi = nir.subtract(red).divide(nir.add(red)).rename("NDVI");
  return img.addBands(ndvi).select(["NDVI"]);
}

// ---------------------------
// Build merged annual NDVI stack (L5 + L7)
// ---------------------------
var ndviL5 = l5
  .filterDate(start, end)
  .map(maskC2L2)
  .map(addNDVI_L5);

var ndviL7 = l7
  .filterDate(start, end)
  .map(maskC2L2)
  .map(addNDVI_L7);

var annualNDVI = ndviL5.merge(ndviL7);

// Optional sanity checks
print("L5 scenes:", ndviL5.size());
print("L7 scenes:", ndviL7.size());
print("Total scenes:", annualNDVI.size());

// ---------------------------
// Annual per-pixel summaries across time
// ---------------------------
var ndviMeanImg   = annualNDVI.mean().rename("ndvi_mean");
var ndviMedianImg = annualNDVI.median().rename("ndvi_median");
var ndviMaxImg    = annualNDVI.max().rename("ndvi_max");
var nObsImg       = annualNDVI.count().rename("nobs");

var summaryImg = ndviMeanImg
  .addBands(ndviMedianImg)
  .addBands(ndviMaxImg)
  .addBands(nObsImg);

// ---------------------------
// Reduce to tracts (robust band naming)
// ---------------------------
var reducer = ee.Reducer.mean().forEachBand(summaryImg);

var reduced = summaryImg.reduceRegions({
  collection: tracts2010,
  reducer: reducer,
  crs: summaryImg.projection(),
  scale: 30,
  tileScale: 8
});

// Check property names/values
print("Reduced first feature:", reduced.first());

var tractStats = reduced.map(function (f) {
  return ee.Feature(null, {
    GISJOIN: f.get("GISJOIN"),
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
Export.table.toDrive({
  maxPixels: 1e13,

  collection: tractStats,
  description: "tract2010_L5L7C2L2_NDVI_mean_median_max_" + year,
  fileFormat: "CSV"
});
