const doctorConsultation = "Includes the NPR 1,000 doctor consultation fee.";

export const enrollmentPrograms = {
  basic: { name: "One Month Program", durationMonths: 1, price: 7000, features: [
    "Personalized diet plan and ongoing guidance to get started.", doctorConsultation,
  ] },
  standard: { name: "3 Months Program", durationMonths: 3, price: 18500, features: [
    "Regular plan updates to support sustainable weight loss and healthier habits.", doctorConsultation,
  ] },
  premium: { name: "6 Months Program", durationMonths: 6, price: 31000, features: [
    "Long-term lifestyle support, ongoing monitoring, and personalized nutrition guidance.", doctorConsultation,
  ] },
  transformation: { name: "Transformation Program", durationMonths: null, price: 51000, features: [
    "Personalized support and diet planning until you reach your agreed goal.", doctorConsultation,
  ] },
};
