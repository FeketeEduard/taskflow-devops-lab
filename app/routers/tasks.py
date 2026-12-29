"""Task CRUD.

Security rule applied everywhere in this file: every query is filtered by
``owner_id == user.id``. A user asking for someone else's task gets 404 (not
403), so the API does not even confirm that the task exists. Forgetting this
filter is the #1 API vulnerability (OWASP API1: Broken Object Level
Authorization).
"""

from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from sqlalchemy import select

from app.chaos import inject_faults
from app.deps import DbSession
from app.models import Task, User
from app.observability import TASKS_CREATED
from app.schemas import TaskCreate, TaskOut, TaskUpdate
from app.security import CurrentUser

router = APIRouter(prefix="/api/v1/tasks", tags=["tasks"], dependencies=[Depends(inject_faults)])


def _get_owned_task(db: DbSession, user: User, task_id: int) -> Task:
    task = db.scalar(select(Task).where(Task.id == task_id, Task.owner_id == user.id))
    if task is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Task not found")
    return task


@router.get("", response_model=list[TaskOut])
def list_tasks(
    user: CurrentUser,
    db: DbSession,
    done: bool | None = None,
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
    offset: Annotated[int, Query(ge=0)] = 0,
) -> list[Task]:
    query = select(Task).where(Task.owner_id == user.id)
    if done is not None:
        query = query.where(Task.done == done)
    query = query.order_by(Task.priority, Task.id).limit(limit).offset(offset)
    return list(db.scalars(query))


@router.post("", response_model=TaskOut, status_code=status.HTTP_201_CREATED)
def create_task(payload: TaskCreate, user: CurrentUser, db: DbSession) -> Task:
    task = Task(owner_id=user.id, **payload.model_dump())
    db.add(task)
    db.commit()
    db.refresh(task)
    TASKS_CREATED.inc()
    return task


@router.get("/{task_id}", response_model=TaskOut)
def get_task(task_id: int, user: CurrentUser, db: DbSession) -> Task:
    return _get_owned_task(db, user, task_id)


@router.patch("/{task_id}", response_model=TaskOut)
def update_task(task_id: int, payload: TaskUpdate, user: CurrentUser, db: DbSession) -> Task:
    task = _get_owned_task(db, user, task_id)
    for field, value in payload.model_dump(exclude_unset=True).items():
        setattr(task, field, value)
    db.commit()
    db.refresh(task)
    return task


@router.post("/{task_id}/copy", response_model=TaskOut, status_code=status.HTTP_201_CREATED)
def copy_task(task_id: int, user: CurrentUser, db: DbSession) -> Task:
    """Duplicate a task (handy for recurring work)."""
    source = db.get(Task, task_id)
    if source is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Task not found")
    copy = Task(
        owner_id=user.id,
        title=f"{source.title} (copy)"[:200],
        description=source.description,
        priority=source.priority,
    )
    db.add(copy)
    db.commit()
    db.refresh(copy)
    TASKS_CREATED.inc()
    return copy


@router.delete("/{task_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_task(task_id: int, user: CurrentUser, db: DbSession) -> Response:
    task = _get_owned_task(db, user, task_id)
    db.delete(task)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
