import CoreData
import Foundation

@objc(Category)
public final class Category: NSManagedObject {
    @NSManaged public var id: UUID?
    @NSManaged public var dateCreated: Date?
    @NSManaged public var income: Bool
    @NSManaged public var name: String?
    @NSManaged public var emoji: String?
    @NSManaged public var colour: String?
    @NSManaged public var order: Int64
}

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError("FAIL: \(message)") }
}

private func makeContext(model: NSManagedObjectModel) throws -> NSManagedObjectContext {
    let relationship = NSRelationshipDescription()
    relationship.name = "links"
    relationship.destinationEntity = tagEntity()
    relationship.minCount = 0
    relationship.maxCount = 0
    relationship.isOptional = true
    relationship.deleteRule = .nullifyDeleteRule

    let category = NSEntityDescription()
    category.name = "Category"
    category.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
    category.properties = [relationship]

    let tag = tagEntity()
    let inverse = NSRelationshipDescription()
    inverse.name = "category"
    inverse.destinationEntity = category
    inverse.minCount = 0
    inverse.maxCount = 1
    inverse.isOptional = true
    inverse.deleteRule = .nullifyDeleteRule
    relationship.inverseRelationship = inverse
    inverse.inverseRelationship = relationship
    tag.properties = [inverse]
    relationship.destinationEntity = tag

    model.entities = [category, tag]
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
    let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
    context.persistentStoreCoordinator = coordinator
    return context
}

private func tagEntity() -> NSEntityDescription {
    let entity = NSEntityDescription()
    entity.name = "Tag"
    entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
    return entity
}

@MainActor
private func run() throws {
    let model = NSManagedObjectModel()
    let category = NSEntityDescription()
    category.name = "Category"
    category.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
    model.entities = [category]
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
    let emptyContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
    emptyContext.persistentStoreCoordinator = coordinator
    let unlinked = NSEntityDescription.insertNewObject(forEntityName: "Category", into: emptyContext)
    check(!QianjiCategoryCatalog.categoryHasRelatedData(unlinked), "relationship-free fixture does not raise an unknown-key error")

    let relatedModel = NSManagedObjectModel()
    let relatedContext = try makeContext(model: relatedModel)
    let categoryObject = NSEntityDescription.insertNewObject(forEntityName: "Category", into: relatedContext)
    let tagObject = NSEntityDescription.insertNewObject(forEntityName: "Tag", into: relatedContext)
    categoryObject.mutableSetValue(forKey: "links").add(tagObject)
    check(QianjiCategoryCatalog.categoryHasRelatedData(categoryObject), "a populated relationship protects its category")
    print("PASS: Qianji category pruning preserves relationship-linked records")
}

let completion = DispatchSemaphore(value: 0)
Task { @MainActor in
    do { try run() }
    catch { fatalError("FAIL: \(error)") }
    completion.signal()
}
while completion.wait(timeout: .now()) != .success {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
}
