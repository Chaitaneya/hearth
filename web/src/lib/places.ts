// Where a Big Fire wish can say it's from: a big city, or just the country. A first name and a small town could point to
// one person, so only cities of roughly half a million people or more are here; everyone else shows their country.
// Used by the form (to offer them) and by the Worker (to check what arrives).

const CODES = ('AD AE AF AG AI AL AM AO AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BW BY BZ CA CC CD CF CG CH CI CK CL ' +
  'CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GT GU GW GY HK ' +
  'HN HR HT HU ID IE IL IM IN IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ' +
  'ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU ' +
  'RW SA SB SC SD SE SG SH SI SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG US UY UZ VA VC VE VG VI VN ' +
  'VU WF WS XK YE YT ZA ZM ZW').split(' ')

const list = (s: string) => s.split(', ')
export const CITIES: Record<string, string[]> = {
  IN: list('Agra, Ahmedabad, Amritsar, Bengaluru, Bhopal, Bhubaneswar, Chandigarh, Chennai, Coimbatore, Dehradun, Delhi, Faridabad, Ghaziabad, Gurugram, ' +
    'Guwahati, Gwalior, Hyderabad, Indore, Jabalpur, Jaipur, Jodhpur, Kanpur, Kochi, Kolkata, Kota, Kozhikode, Lucknow, Ludhiana, Madurai, Meerut, ' +
    'Mumbai, Mysuru, Nagpur, Nashik, Navi Mumbai, Noida, Patna, Prayagraj, Pune, Raipur, Rajkot, Ranchi, Srinagar, Surat, Thane, Thiruvananthapuram, ' +
    'Tiruchirappalli, Vadodara, Varanasi, Vijayawada, Visakhapatnam'),
  US: list('Austin, Boston, Charlotte, Chicago, Columbus, Dallas, Denver, Detroit, El Paso, Fort Worth, Houston, Indianapolis, Jacksonville, Las Vegas, ' +
    'Los Angeles, Memphis, Milwaukee, Nashville, New York, Oklahoma City, Philadelphia, Phoenix, Portland, San Antonio, San Diego, San Francisco, ' +
    'San Jose, Seattle, Washington DC'),
  GB: list('Birmingham, Glasgow, Leeds, Liverpool, London, Manchester, Sheffield, Edinburgh, Bristol'),
  CA: list('Calgary, Edmonton, Mississauga, Montreal, Ottawa, Toronto, Vancouver, Winnipeg'),
  AU: list('Adelaide, Brisbane, Melbourne, Perth, Sydney'),
  NZ: list('Auckland'),
  DE: list('Berlin, Bremen, Cologne, Dortmund, Dresden, Düsseldorf, Essen, Frankfurt, Hamburg, Hanover, Leipzig, Munich, Nuremberg, Stuttgart'),
  FR: list('Lyon, Marseille, Paris, Toulouse'),
  ES: list('Barcelona, Madrid, Málaga, Seville, Valencia, Zaragoza'),
  IT: list('Genoa, Milan, Naples, Palermo, Rome, Turin'),
  PT: list('Lisbon'),
  NL: list('Amsterdam, Rotterdam, The Hague'),
  BE: list('Antwerp, Brussels'),
  IE: list('Dublin'),
  DK: list('Copenhagen'),
  SE: list('Gothenburg, Stockholm'),
  NO: list('Oslo'),
  FI: list('Helsinki'),
  PL: list('Kraków, Łódź, Poznań, Warsaw, Wrocław'),
  CZ: list('Prague'),
  AT: list('Vienna'),
  HU: list('Budapest'),
  RO: list('Bucharest'),
  BG: list('Sofia'),
  RS: list('Belgrade'),
  HR: list('Zagreb'),
  GR: list('Athens'),
  UA: list('Dnipro, Kharkiv, Kyiv, Lviv, Odesa'),
  LT: list('Vilnius'),
  LV: list('Riga'),
  RU: list('Kazan, Moscow, Novosibirsk, Saint Petersburg, Yekaterinburg'),
  TR: list('Ankara, Antalya, Bursa, Istanbul, İzmir'),
  GE: list('Tbilisi'),
  AM: list('Yerevan'),
  AZ: list('Baku'),
  KZ: list('Almaty, Astana'),
  UZ: list('Tashkent'),
  AE: list('Abu Dhabi, Dubai, Sharjah'),
  SA: list('Dammam, Jeddah, Mecca, Medina, Riyadh'),
  QA: list('Doha'),
  JO: list('Amman'),
  LB: list('Beirut'),
  IL: list('Jerusalem, Tel Aviv'),
  IQ: list('Baghdad, Basra, Erbil'),
  IR: list('Isfahan, Mashhad, Shiraz, Tabriz, Tehran'),
  PK: list('Faisalabad, Islamabad, Karachi, Lahore, Multan, Peshawar, Rawalpindi'),
  BD: list('Chattogram, Dhaka, Khulna'),
  NP: list('Kathmandu'),
  LK: list('Colombo'),
  CN: list('Beijing, Chengdu, Chongqing, Guangzhou, Hangzhou, Nanjing, Shanghai, Shenzhen, Suzhou, Tianjin, Wuhan, Xi’an'),
  HK: list('Hong Kong'),
  TW: list('Kaohsiung, Taichung, Tainan, Taipei'),
  JP: list('Fukuoka, Hiroshima, Kobe, Kyoto, Nagoya, Osaka, Sapporo, Sendai, Tokyo, Yokohama'),
  KR: list('Busan, Daegu, Daejeon, Gwangju, Incheon, Seoul'),
  SG: list('Singapore'),
  MY: list('Johor Bahru, Kuala Lumpur'),
  ID: list('Bandung, Jakarta, Makassar, Medan, Semarang, Surabaya'),
  PH: list('Cebu City, Davao City, Manila, Quezon City'),
  TH: list('Bangkok'),
  VN: list('Da Nang, Hanoi, Ho Chi Minh City'),
  KH: list('Phnom Penh'),
  MM: list('Mandalay, Yangon'),
  EG: list('Alexandria, Cairo, Giza'),
  MA: list('Casablanca, Fez, Marrakesh, Rabat, Tangier'),
  TN: list('Tunis'),
  DZ: list('Algiers, Oran'),
  NG: list('Abuja, Ibadan, Kano, Lagos, Port Harcourt'),
  GH: list('Accra, Kumasi'),
  KE: list('Mombasa, Nairobi'),
  ET: list('Addis Ababa'),
  UG: list('Kampala'),
  TZ: list('Dar es Salaam'),
  RW: list('Kigali'),
  SN: list('Dakar'),
  CI: list('Abidjan'),
  ZA: list('Cape Town, Durban, Johannesburg, Pretoria'),
  ZW: list('Harare'),
  ZM: list('Lusaka'),
  MX: list('Guadalajara, León, Mérida, Mexico City, Monterrey, Puebla, Querétaro, Tijuana'),
  BR: list('Belo Horizonte, Brasília, Curitiba, Fortaleza, Manaus, Porto Alegre, Recife, Rio de Janeiro, Salvador, São Paulo'),
  AR: list('Buenos Aires, Córdoba, Rosario'),
  CL: list('Santiago'),
  CO: list('Barranquilla, Bogotá, Cali, Medellín'),
  PE: list('Arequipa, Lima, Trujillo'),
  EC: list('Guayaquil, Quito'),
  UY: list('Montevideo'),
  VE: list('Caracas, Maracaibo'),
  BO: list('La Paz, Santa Cruz'),
  PY: list('Asunción'),
  CU: list('Havana'),
  DO: list('Santo Domingo'),
  GT: list('Guatemala City'),
}

const names = new Intl.DisplayNames(['en'], { type: 'region' })
export const countryName = (code: string) => names.of(code) ?? code

/** Every country, by name. */
export const countries = () => CODES.map((code) => ({ code, name: countryName(code) })).sort((a, b) => a.name.localeCompare(b.name, 'en'))

/** What strangers see: the city if it's one of the big ones, otherwise the country. Null: not a place we know. */
export function placeShown(country: unknown, city: unknown): string | null {
  if (typeof country !== 'string' || !CODES.includes(country)) return null
  if (city === null || city === undefined || city === '') return countryName(country)
  return typeof city === 'string' && (CITIES[country] ?? []).includes(city) ? city : null
}

/** The other way, to fill the form in again. */
export function placeFrom(shown: string): { country: string; city: string } | null {
  for (const [country, cities] of Object.entries(CITIES)) if (cities.includes(shown)) return { country, city: shown }
  const code = CODES.find((c) => countryName(c) === shown)
  return code ? { country: code, city: '' } : null
}
