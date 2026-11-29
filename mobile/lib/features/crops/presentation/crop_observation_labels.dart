import '../data/models/crop_observation.dart';

String cropObservationCategoryLabel(CropObservationCategory value) =>
    switch (value) {
      CropObservationCategory.general => 'General',
      CropObservationCategory.growth => 'Growth',
      CropObservationCategory.irrigation => 'Irrigation',
      CropObservationCategory.pestOrDiseaseSymptom =>
        'Pest or Disease Symptoms',
      CropObservationCategory.soil => 'Soil',
      CropObservationCategory.other => 'Other',
    };
