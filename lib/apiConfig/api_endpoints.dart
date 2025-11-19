import 'api_config.dart';

class ApiEndpoints {
  static String baseUrl = ApiConfig.getBaseUrl();


  static String validateQrCode(String qrCode) {// studentNumber hash
    return "$baseUrl/graduate/validation/$qrCode";
  }
  static String updateStatus(){
    return "$baseUrl/graduate/update";
  }
  static String getByStudentNumber(int studentNumber){
    return "$baseUrl/graduate/get-student-by-id/$studentNumber";
  }

}