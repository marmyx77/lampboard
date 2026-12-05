import Foundation
import LampBoardCore
import TestKit

/// «New project…» ⇧⌘N: each way in does what its words promise once the project is made.
enum NewProjectDoorSuite {

    static let suite = TestSuite("New project: what each way in does once the project is made (item 103)", [

        TestCase("«Start empty» promises a folder and a conversation, and starts the conversation") { t in
            let empty = NewProjectDoor.none
            t.expectEqual(empty.title, "Start empty")
            t.expectEqual(empty.about, "A folder and a conversation.")
            // 3.0.100: the folder was made and the centre stayed on «Choose a project…».
            t.expectEqual(empty.follow, .conversation, "the conversation starts and opens at the centre")
        },

        TestCase("The other ways in keep what they do: the chief's first conversation, or the team gallery") { t in
            t.expectEqual(NewProjectDoor.talk.follow, .interview)
            t.expectEqual(NewProjectDoor.task.follow, .interview)
            t.expectEqual(NewProjectDoor.team.follow, .gallery)
            t.expectEqual(NewProjectDoor.allCases.map(\.create), ["Create and talk", "Create and give the task", "Choose a team", "Create"])
        },

        TestCase("Only a first conversation needs a machine with lampd: «Start empty» is offered anywhere") { t in
            t.expectNil(NewProjectDoor.none.place(machine: "", hosts: []))
            t.expectNil(NewProjectDoor.team.place(machine: "", hosts: []))
        },
    ])
}
