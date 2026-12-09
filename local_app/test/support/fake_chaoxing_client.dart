import 'package:study_assistant_mobile/src/local/chaoxing_local_client.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';

class FakeChaoxingClient extends ChaoxingLocalClient {
  @override
  Future<List<Assignment>> fetchExamList() async => [];
}
