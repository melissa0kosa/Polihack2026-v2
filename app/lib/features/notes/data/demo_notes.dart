import '../../../core/models/note.dart';
import 'notes_repository.dart';

/// Demo notes for the demo lectures in `courses/data/demo_data.dart`, shown
/// until the local database (#13) and worker client (#22) are connected.
InMemoryNotesRepository demoNotesRepository() => InMemoryNotesRepository([
  for (final id in const [
    'demo-ads-0',
    'demo-ads-1',
    'demo-ads-2',
    'demo-ads-3',
  ])
    demoNote(id),
]);

/// A heaps lecture note, shaped like contracts §3.3 `GET .../notes`.
Note demoNote(String lectureId) {
  Map<String, Object?> cite(int slide, [String? quote, double? sec]) => {
    'lecture_id': lectureId,
    'slide': slide,
    'start_sec': ?sec,
    'end_sec': sec == null ? null : sec + 38,
    'quote': ?quote,
  };

  return Note.fromJson({
    'id': 'note-$lectureId',
    'lecture_id': lectureId,
    'language': 'en',
    'verified': false,
    'model': 'demo',
    'generated_at': '2026-12-05T14:03:00Z',
    'content': {
      'summary': {
        'text':
            'This lecture introduces binary heaps and shows how they '
            'implement priority queues efficiently. It covers the heap '
            'property, the array representation, sift-up and sift-down, and '
            'building a heap in linear time. It ends with heapsort and the '
            'running time of each operation.',
        'citations': [cite(2), cite(3)],
      },
      'sections': [
        {
          'id': 's1',
          'heading': 'What is a heap?',
          'bullets': [
            {
              'id': 's1b1',
              'text':
                  'A binary heap is a complete binary tree where each parent '
                  'is smaller than or equal to its children (min-heap).',
              'citations': [
                cite(5, 'A heap is a complete binary tree', 1834.5),
              ],
              'verified': true,
            },
            {
              'id': 's1b2',
              'text':
                  'The smallest element is always at the root, so reading '
                  'the minimum takes O(1).',
              'citations': [cite(6)],
              'verified': true,
            },
            {
              'id': 's1b3',
              'text':
                  'A max-heap is the mirror image: every parent is greater '
                  'than or equal to its children.',
              'citations': [cite(7)],
              'verified': true,
            },
          ],
        },
        {
          'id': 's2',
          'heading': 'Array representation',
          'bullets': [
            {
              'id': 's2b1',
              'text':
                  'The tree is stored level by level in an array: the '
                  'children of index i are at 2i + 1 and 2i + 2, the parent '
                  'at (i - 1) / 2.',
              'citations': [cite(9, 'left = 2i + 1, right = 2i + 2')],
              'verified': true,
            },
            {
              'id': 's2b2',
              'text':
                  'No pointers are needed, which makes heaps compact and '
                  'cache-friendly.',
              'citations': [cite(10)],
              'verified': false,
            },
          ],
        },
        {
          'id': 's3',
          'heading': 'Insert and extract-min',
          'bullets': [
            {
              'id': 's3b1',
              'text':
                  'Insert adds the element at the end and sifts it up while '
                  'it is smaller than its parent: O(log n).',
              'citations': [cite(12), cite(13, null, 2410)],
              'verified': true,
            },
            {
              'id': 's3b2',
              'text':
                  'Extract-min moves the last element to the root and sifts '
                  'it down, swapping with the smaller child: O(log n).',
              'citations': [cite(14, 'swap with the smaller child')],
              'verified': true,
            },
          ],
        },
        {
          'id': 's4',
          'heading': 'Building a heap and heapsort',
          'bullets': [
            {
              'id': 's4b1',
              'text':
                  'Build-heap sifts down every non-leaf node from the last '
                  'one to the root, which takes O(n) in total, not '
                  'O(n log n).',
              'citations': [cite(20), cite(21)],
              'verified': true,
            },
            {
              'id': 's4b2',
              'text':
                  'Heapsort builds a max-heap, then repeatedly swaps the root '
                  'to the end of the array: O(n log n), in place, not stable.',
              'citations': [cite(24, null, 3725)],
              'verified': true,
            },
          ],
        },
      ],
      'key_concepts': [
        {
          'id': 'k1',
          'term': 'Heap property',
          'explanation':
              'Every parent node is ordered relative to its children, so '
              'the minimum (or maximum) is always at the root.',
          'example':
              'In [1, 3, 2, 7, 4], every parent at index i is <= its '
              'children at 2i+1 and 2i+2.',
          'citations': [cite(6)],
        },
        {
          'id': 'k2',
          'term': 'Priority queue',
          'explanation':
              'An abstract data type where you always remove the element '
              'with the highest priority first. A heap is its usual '
              'implementation.',
          'citations': [cite(3)],
        },
      ],
      'glossary': [
        {
          'term': 'Sift-down',
          'definition':
              'Moving a node down the tree until the heap property holds '
              'again.',
          'original_term': 'cernere în jos',
          'citations': [cite(14)],
        },
        {
          'term': 'Complete binary tree',
          'definition':
              'A binary tree where every level is full except possibly the '
              'last, which is filled from the left.',
          'citations': [cite(5)],
        },
      ],
      'exam_topics': [
        {
          'id': 'e1',
          'topic': 'Time complexity of insert and extract-min',
          'why': 'The lecturer said this is asked every year.',
          'citations': [cite(30, null, 4102)],
        },
        {
          'id': 'e2',
          'topic': 'Why build-heap is O(n)',
          'why': 'Shown as a proof on the board and marked as important.',
          'citations': [cite(21)],
        },
      ],
    },
  });
}
